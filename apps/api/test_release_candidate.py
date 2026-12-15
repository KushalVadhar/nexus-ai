import asyncio
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import httpx

from agent.runner import AgentRunner
from agent.storage import AgentLedger
from main import app, providers
from optimizer import OptimizationConfig, TokenOptimizer
from usage.models import BudgetConfig
from usage.storage import UsageLedger


class ReleaseCandidateTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.usage_ledger = UsageLedger(
            Path(self.tmp.name) / "usage.sqlite3",
            BudgetConfig(daily_token_budget=50000, requests_per_day=100),
        )
        self.agent_ledger = AgentLedger(Path(self.tmp.name) / "agent.sqlite3")
        self.runner = AgentRunner(
            self.agent_ledger, usage_ledger=self.usage_ledger, providers=providers
        )
        self.addAsyncCleanup(self.runner.close)

        prev_usage = getattr(app.state, "usage_ledger", None)
        prev_runner = getattr(app.state, "agent_runner", None)
        app.state.usage_ledger = self.usage_ledger
        app.state.agent_runner = self.runner
        self.addCleanup(
            lambda: (
                setattr(app.state, "usage_ledger", prev_usage),
                setattr(app.state, "agent_runner", prev_runner),
            )
        )
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
        self.addAsyncCleanup(self.client.aclose)

    async def test_readiness_and_request_id_header(self):
        res = await self.client.get("/ready")
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.json()["status"], "ready")
        self.assertIn("x-request-id", res.headers)

    async def test_optimization_modes_fast_balanced_deep(self):
        long_msgs = [
            {"role": "user" if i % 2 == 0 else "assistant", "content": f"Turn {i} " * 400}
            for i in range(6)
        ] + [{"role": "user", "content": "Keep this final instruction."}]

        fast = TokenOptimizer(OptimizationConfig.for_mode("fast")).optimize(long_msgs)
        deep = TokenOptimizer(OptimizationConfig.for_mode("deep")).optimize(long_msgs)
        self.assertLessEqual(fast.optimized_input_tokens, deep.optimized_input_tokens)
        self.assertEqual(fast.messages[-1]["content"], "Keep this final instruction.")
        self.assertEqual(deep.messages[-1]["content"], "Keep this final instruction.")

    async def test_agent_workflows_and_retry(self):
        with patch.dict(os.environ, {"AI_PROVIDER": "mock"}):
            res = await self.client.post(
                "/agent/runs",
                json={
                    "goal": "Prepare for a backend systems interview",
                    "workflow": "interview_prep",
                    "max_steps": 4,
                },
            )
            self.assertEqual(res.status_code, 202)
            run_id = res.json()["id"]
            for _ in range(40):
                fetched = (await self.client.get(f"/agent/runs/{run_id}")).json()
                if fetched["status"] in {"completed", "failed", "cancelled"}:
                    break
                await asyncio.sleep(0.02)
            self.assertEqual(fetched["status"], "completed")
            self.assertEqual(fetched["workflow"], "interview_prep")

            # Test cancel + retry flow
            res2 = await self.client.post(
                "/agent/runs",
                json={
                    "goal": "Compare SQLite and Postgres",
                    "workflow": "research_analysis",
                    "require_approval": True,
                },
            )
            rid2 = res2.json()["id"]
            await asyncio.sleep(0.05)
            await self.client.post(f"/agent/runs/{rid2}/cancel")
            for _ in range(30):
                cur = (await self.client.get(f"/agent/runs/{rid2}")).json()
                if cur["status"] == "cancelled":
                    break
                await asyncio.sleep(0.02)
            self.assertEqual(cur["status"], "cancelled")

            retried = await self.client.post(f"/agent/runs/{rid2}/retry")
            self.assertEqual(retried.status_code, 202)
            await self.client.post(f"/agent/runs/{retried.json()['id']}/cancel")

    async def test_codeatlas_security_and_consent(self):
        # Path traversal and .env files must be rejected
        for bad_path in ("../secret.py", "/etc/passwd", "apps/api/.env"):
            res = await self.client.post(
                "/codeatlas/analyze", json={"files": {bad_path: "x = 1"}}
            )
            self.assertEqual(res.status_code, 422)

        # Secret content must be rejected
        secret_res = await self.client.post(
            "/codeatlas/analyze",
            json={"files": {"app.py": "KEY = 'sk-1234567890abcdef1234567890'"}},
        )
        self.assertEqual(secret_res.status_code, 422)

        # Valid static analysis
        ok_res = await self.client.post(
            "/codeatlas/analyze",
            json={
                "files": {
                    "apps/api/main.py": "import os\nclass App:\n    pass\ndef run():\n    return 1\n",
                    "apps/client/lib/main.dart": "import 'package:flutter/material.dart';\nvoid main() {}\n",
                }
            },
        )
        self.assertEqual(ok_res.status_code, 200)
        body = ok_res.json()
        self.assertEqual(body["relationship_source"], "verified_static_analysis")
        self.assertEqual(body["file_count"], 2)
        self.assertIn("apps/api/main.py", body["entry_points"])

        # AI Q&A without consent must be rejected
        no_consent = await self.client.post(
            "/codeatlas/ask",
            json={
                "files": {"apps/api/main.py": "def run():\n    return 1\n"},
                "question": "Where does it start?",
                "consent_to_send_to_provider": False,
            },
        )
        self.assertEqual(no_consent.status_code, 400)

        # AI Q&A with consent succeeds in mock mode
        with patch.dict(os.environ, {"AI_PROVIDER": "mock"}):
            with_consent = await self.client.post(
                "/codeatlas/ask",
                json={
                    "files": {"apps/api/main.py": "def run():\n    return 1\n"},
                    "question": "Where does it start?",
                    "consent_to_send_to_provider": True,
                },
            )
        self.assertEqual(with_consent.status_code, 200)
        self.assertEqual(with_consent.json()["relationship_source"], "ai_inferred")
