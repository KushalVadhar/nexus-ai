import asyncio
import json
import os
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch

import httpx

from main import app, providers
from optimizer import OptimizationConfig, TokenOptimizer
from providers import OpenAIProvider
from studio.engine import Engine
from studio.graph import Edge, Graph, Node
from studio.storage import Ledger
from usage.limiter import RequestGuard, RequestRejected
from usage.models import BudgetConfig, BudgetUpdate
from usage.storage import BudgetExceededError, UsageLedger


class OptimizerTests(unittest.TestCase):
    def test_whitespace_and_history_dedup_and_trimming(self):
        opt = TokenOptimizer(OptimizationConfig(max_input_tokens=60, preserve_recent_turns=1))
        messages = [
            {"role": "user", "content": "Old question   \n\n\n\nwith extra blanks"},
            {"role": "assistant", "content": "Repeated answer"},
            {"role": "assistant", "content": "Repeated answer"},
            {"role": "user", "content": "A very long earlier message " * 15},
            {"role": "user", "content": "Final essential question"},
        ]
        res = opt.optimize(messages)
        self.assertGreater(res.original_input_tokens, res.optimized_input_tokens)
        self.assertGreater(res.tokens_saved, 0)
        self.assertGreater(res.reduction_pct, 0.0)
        self.assertEqual(res.messages[-1]["content"], "Final essential question")
        self.assertIn("normalize_whitespace", res.applied_techniques)
        self.assertIn("context_window_trim", res.applied_techniques)


class UsageLedgerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.db_path = Path(self.tmp.name) / "usage.sqlite3"
        self.ledger = UsageLedger(
            self.db_path,
            BudgetConfig(
                daily_token_budget=1000,
                warning_threshold_pct=80.0,
                requests_per_minute=10,
                requests_per_day=5,
            ),
        )

    def test_budget_reservation_reconciliation_and_utc_reset(self):
        day1 = datetime(2026, 12, 10, 23, 55, 0, tzinfo=timezone.utc)
        res1 = self.ledger.reserve_budget(300, now=day1)
        status_mid = self.ledger.budget_status(now=day1)
        self.assertEqual(status_mid.tokens_reserved_today, 300)
        self.assertEqual(status_mid.tokens_remaining, 700)
        self.assertEqual(status_mid.seconds_until_reset, 300)
        self.assertEqual(status_mid.next_reset_at, "2026-12-11T00:00:00Z")

        self.ledger.reconcile(
            res1,
            source="chat",
            provider="openai",
            model="gpt-4o-mini",
            status="completed",
            input_tokens=500,
            output_tokens=350,
            total_tokens=850,
            is_estimated=False,
            accounting_source="provider",
            conversation_id="conv-1",
            workflow="Summarize Text",
            tokens_saved=40,
            latency_ms=120.5,
            now=day1,
        )
        after = self.ledger.budget_status(now=day1)
        self.assertEqual(after.tokens_consumed_today, 850)
        self.assertEqual(after.tokens_reserved_today, 0)
        self.assertTrue(after.warning_triggered)
        self.assertFalse(after.budget_exceeded)

        # Next reservation exceeding 1000 must fail
        with self.assertRaises(BudgetExceededError):
            self.ledger.reserve_budget(200, now=day1)

        # Next UTC day resets budget cleanly
        day2 = day1 + timedelta(minutes=6)
        next_status = self.ledger.budget_status(now=day2)
        self.assertEqual(next_status.tokens_consumed_today, 0)
        self.assertEqual(next_status.tokens_remaining, 1000)
        self.assertFalse(next_status.warning_triggered)

    def test_daily_request_limit_and_summary(self):
        now = datetime(2026, 12, 10, 12, 0, 0, tzinfo=timezone.utc)
        for i in range(5):
            r = self.ledger.reserve_budget(10, now=now)
            self.ledger.reconcile(
                r,
                source="chat",
                provider="mock",
                model="mock-deterministic",
                status="completed",
                input_tokens=5,
                output_tokens=5,
                total_tokens=10,
                is_estimated=True,
                accounting_source="simulated",
                workflow="Explain a Concept" if i % 2 == 0 else None,
                tokens_saved=3,
                latency_ms=15.0,
                now=now,
            )
        with self.assertRaises(BudgetExceededError):
            self.ledger.reserve_budget(10, now=now)

        summary = self.ledger.summary("today", now=now)
        self.assertEqual(summary.total_requests, 5)
        self.assertEqual(summary.successful_requests, 5)
        self.assertEqual(summary.total_tokens, 50)
        self.assertEqual(summary.simulated_tokens, 50)
        self.assertEqual(summary.total_tokens_saved, 15)
        self.assertGreaterEqual(len(summary.by_workflow), 2)


class RequestGuardTests(unittest.IsolatedAsyncioTestCase):
    async def test_rpm_concurrency_and_duplicate_prevention(self):
        guard = RequestGuard(rpm=3, max_concurrent=2, duplicate_window_seconds=2.0)
        await guard.acquire("k1")
        with self.assertRaises(RequestRejected):
            await guard.acquire("k1")  # in-flight duplicate
        await guard.acquire("k2")
        with self.assertRaises(RequestRejected):
            await guard.acquire("k3")  # max concurrent = 2
        await guard.release("k1", succeeded=False)
        # Failed request can be retried immediately
        await guard.acquire("k1")
        await guard.release("k1", succeeded=True, record_recent=True)
        await guard.release("k2", succeeded=True, record_recent=True)
        with self.assertRaises(RequestRejected):
            await guard.acquire("k1")  # recent duplicate within window


class ApiUsageIntegrationTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.usage_ledger = UsageLedger(
            Path(self.tmp.name) / "usage.sqlite3",
            BudgetConfig(daily_token_budget=5000, requests_per_minute=20, requests_per_day=50),
        )
        self.guard = RequestGuard(rpm=20, max_concurrent=4, duplicate_window_seconds=2.0)
        prev_usage = getattr(app.state, "usage_ledger", None)
        prev_guard = getattr(app.state, "request_guard", None)
        app.state.usage_ledger = self.usage_ledger
        app.state.request_guard = self.guard
        self.addCleanup(
            lambda: (
                setattr(app.state, "usage_ledger", prev_usage),
                setattr(app.state, "request_guard", prev_guard),
            )
        )
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
        self.addAsyncCleanup(self.client.aclose)

    async def test_provider_usage_and_optimization_endpoints(self):
        def handler(_request):
            return httpx.Response(
                200,
                json={
                    "choices": [{"message": {"content": "Concise answer."}}],
                    "usage": {"prompt_tokens": 21, "completion_tokens": 7, "total_tokens": 28},
                },
            )

        provider = OpenAIProvider(httpx.MockTransport(handler))
        with (
            patch("main.mode", "openai"),
            patch.dict(providers, {"openai": provider}),
            patch.dict(os.environ, {"OPENAI_API_KEY": "test-only", "OPENAI_MODEL": "gpt-4o-mini"}),
        ):
            res = await self.client.post(
                "/chat",
                json={
                    "messages": [{"role": "user", "content": "Hello   \n\n\n\nworld"}],
                    "conversation_id": "conv-abc",
                    "workflow": "Draft a Reply",
                    "optimize": True,
                    "include_usage": True,
                },
            )
        self.assertEqual(res.status_code, 200)
        data = res.json()
        self.assertEqual(data["usage"]["input_tokens"], 21)
        self.assertEqual(data["usage"]["output_tokens"], 7)
        self.assertEqual(data["usage"]["total_tokens"], 28)
        self.assertFalse(data["usage"]["is_estimated"])
        self.assertEqual(data["usage"]["accounting_source"], "provider")
        self.assertIsNotNone(data["optimization"])

        summary = (await self.client.get("/usage/summary?range=today")).json()
        self.assertEqual(summary["total_requests"], 1)
        self.assertEqual(summary["provider_measured_tokens"], 28)
        self.assertEqual(summary["by_workflow"][0]["key"], "Draft a Reply")

        updated_budget = (
            await self.client.put("/usage/budget", json={"daily_token_budget": 12000})
        ).json()
        self.assertEqual(updated_budget["daily_token_budget"], 12000)

    async def test_studio_llm_node_records_usage(self):
        studio_ledger = Ledger(Path(self.tmp.name) / "studio.sqlite3")
        engine = Engine(studio_ledger, usage_ledger=self.usage_ledger, providers=providers)
        self.addAsyncCleanup(engine.close)
        graph = Graph(
            schema_version=1,
            name="Live LLM Test",
            nodes=[
                Node(id="inp", kind="input", label="Input"),
                Node(id="llm_step", kind="llm", label="LLM Step"),
                Node(id="out", kind="output", label="Output"),
            ],
            edges=[Edge(source="inp", target="llm_step"), Edge(source="llm_step", target="out")],
        )
        saved = studio_ledger.save(graph)
        with patch.dict(os.environ, {"AI_PROVIDER": "mock"}):
            run_id = engine.start(saved["id"], saved["version"], graph, "Check this", 10)
            for _ in range(40):
                if studio_ledger.run(run_id)["status"] != "running":
                    break
                await asyncio.sleep(0.02)
        run = studio_ledger.run(run_id)
        self.assertEqual(run["status"], "completed")
        events = studio_ledger.events(run_id)
        llm_completed = [e for e in events if e["node"] == "llm_step" and e["status"] == "completed"]
        self.assertEqual(len(llm_completed), 1)
        self.assertIn("usage", llm_completed[0]["data"])
        self.assertEqual(self.usage_ledger.summary("today").total_requests, 1)
