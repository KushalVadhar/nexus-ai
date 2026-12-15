import asyncio
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import httpx

from agent.runner import AgentRunner
from agent.storage import AgentLedger
from main import app, providers
from usage.limiter import RequestGuard
from usage.models import BudgetConfig
from usage.storage import UsageLedger


class EndToEndJourneyTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.usage_path = Path(self.tmp.name) / "usage.sqlite3"
        self.agent_path = Path(self.tmp.name) / "agent.sqlite3"
        self.usage_ledger = UsageLedger(
            self.usage_path,
            BudgetConfig(daily_token_budget=3000, requests_per_minute=50, requests_per_day=50),
        )
        self.guard = RequestGuard(rpm=50, max_concurrent=4, duplicate_window_seconds=0.0)
        self.agent_ledger = AgentLedger(self.agent_path)
        self.runner = AgentRunner(
            self.agent_ledger, usage_ledger=self.usage_ledger, providers=providers
        )
        self.addAsyncCleanup(self.runner.close)

        prev_usage = getattr(app.state, "usage_ledger", None)
        prev_guard = getattr(app.state, "request_guard", None)
        prev_runner = getattr(app.state, "agent_runner", None)
        app.state.usage_ledger = self.usage_ledger
        app.state.request_guard = self.guard
        app.state.agent_runner = self.runner
        self.addCleanup(
            lambda: (
                setattr(app.state, "usage_ledger", prev_usage),
                setattr(app.state, "request_guard", prev_guard),
                setattr(app.state, "agent_runner", prev_runner),
            )
        )
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
        self.addAsyncCleanup(self.client.aclose)

    async def test_complete_user_journey_and_restart_persistence(self):
        with patch("main.mode", "mock"), patch.dict(os.environ, {"AI_PROVIDER": "mock"}):
            # 1. Health & Readiness
            self.assertEqual((await self.client.get("/health")).status_code, 200)
            ready = await self.client.get("/ready")
            self.assertEqual(ready.status_code, 200)
            self.assertEqual(ready.json()["version"], "1.0.0")

            # 2. Chat with optimization + workflow + idempotent request_id
            chat_res = await self.client.post(
                "/chat",
                json={
                    "messages": [{"role": "user", "content": "Explain   \n\n\ncache invalidation"}],
                    "conversation_id": "conv-journey",
                    "workflow": "Explain a Concept",
                    "request_id": "req-unique-1",
                    "optimize": True,
                    "optimization_mode": "fast",
                    "include_usage": True,
                },
            )
            self.assertEqual(chat_res.status_code, 200)
            self.assertEqual(chat_res.json()["usage"]["accounting_source"], "simulated")

            # 3. Streaming chat with usage
            stream_res = await self.client.post(
                "/chat/stream",
                json={
                    "messages": [{"role": "user", "content": "Give a short example."}],
                    "conversation_id": "conv-journey",
                    "include_usage": True,
                },
            )
            self.assertEqual(stream_res.status_code, 200)
            events = [json.loads(line) for line in stream_res.text.splitlines()]
            self.assertTrue(events[-1]["done"])
            self.assertIn("usage", events[-1])

            # 4. Agent workflow
            ag_res = await self.client.post(
                "/agent/runs",
                json={"goal": "Review cache helper", "workflow": "software_dev", "max_steps": 4},
            )
            self.assertEqual(ag_res.status_code, 202)
            rid = ag_res.json()["id"]
            for _ in range(40):
                cur = (await self.client.get(f"/agent/runs/{rid}")).json()
                if cur["status"] in {"completed", "failed", "cancelled"}:
                    break
                await asyncio.sleep(0.02)
            self.assertEqual(cur["status"], "completed")

            # 5. Usage summary & idempotent reconcile check
            summary = (await self.client.get("/usage/summary?range=today")).json()
            self.assertEqual(summary["total_requests"], 3)

            # Duplicate request_id reconcile must not insert a second row
            self.usage_ledger.reconcile(
                None,
                source="chat",
                provider="mock",
                model="mock-deterministic",
                status="completed",
                input_tokens=10,
                output_tokens=10,
                request_id="req-unique-1",
            )
            self.assertEqual(self.usage_ledger.summary("today").total_requests, 3)

            # 6. Lower budget and verify HTTP 429 enforcement
            await self.client.put("/usage/budget", json={"daily_token_budget": 100})
            blocked = await self.client.post(
                "/chat", json={"messages": [{"role": "user", "content": "Should be blocked"}]}
            )
            self.assertEqual(blocked.status_code, 429)

        # 7. Simulate backend restart by instantiating fresh ledgers against the same SQLite files
        restarted_usage = UsageLedger(self.usage_path)
        restarted_agent = AgentLedger(self.agent_path)
        self.assertEqual(restarted_usage.summary("today").total_requests, 3)
        self.assertEqual(restarted_usage.config.daily_token_budget, 100)
        self.assertEqual(restarted_agent.get_run(rid).status, "completed")
