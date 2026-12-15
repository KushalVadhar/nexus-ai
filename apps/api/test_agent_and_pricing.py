import asyncio
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import httpx

from agent.models import AgentRunRequest
from agent.runner import AgentRunner
from agent.storage import AgentLedger
from agent.tools import ToolRegistry
from main import app, providers
from optimizer import OptimizationConfig, TokenOptimizer
from usage.models import BudgetConfig
from usage.pricing import estimate_cost_usd
from usage.storage import UsageLedger


class AgentToolTests(unittest.TestCase):
    def test_allowlist_and_input_validation(self):
        reg = ToolRegistry()
        with self.assertRaises(ValueError):
            reg.execute("run_shell", "ls")
        with self.assertRaises(ValueError):
            reg.execute("analyze_code_metrics", "x" * 8001)
        metrics = reg.execute("analyze_code_metrics", "def foo():\n    # TODO: check\n    return 1\n")
        self.assertEqual(metrics["total_lines"], 3)
        self.assertEqual(metrics["todo_or_fixme_count"], 1)
        syms = reg.execute("extract_symbols", "class Demo:\n    pass\ndef helper():\n    pass\n")
        self.assertEqual(syms["classes"], ["Demo"])
        self.assertEqual(syms["functions"], ["helper"])


class OptimizerSummaryAndPricingTests(unittest.TestCase):
    def test_extractive_summary_preserves_context_and_pricing_is_opt_in(self):
        opt = TokenOptimizer(
            OptimizationConfig(max_input_tokens=65, preserve_recent_turns=1, summarize_discarded=True)
        )
        messages = [
            {"role": "user", "content": "Constraint: keep API backward compatible " * 8},
            {"role": "assistant", "content": "Understood, preserving API compatibility " * 8},
            {"role": "user", "content": "Implement health endpoint"},
        ]
        res = opt.optimize(messages, workflow="Draft a Reply")
        self.assertIn("extractive_history_summary", res.applied_techniques)
        self.assertEqual(res.messages[-1]["content"], "Implement health endpoint")
        self.assertTrue(res.messages[0]["content"].startswith("[Earlier context summary"))

        with patch.dict(os.environ, {"NEXUS_MODEL_PRICING_JSON": ""}):
            self.assertIsNone(estimate_cost_usd("gpt-4o-mini", 1000, 500))
        with patch.dict(
            os.environ,
            {"NEXUS_MODEL_PRICING_JSON": '{"gpt-4o-mini":{"input_per_1m":0.15,"output_per_1m":0.60}}'},
        ):
            cost = estimate_cost_usd("gpt-4o-mini", 1_000_000, 500_000)
            self.assertAlmostEqual(cost, 0.45, places=6)


class AgentRunnerTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.usage_ledger = UsageLedger(
            Path(self.tmp.name) / "usage.sqlite3",
            BudgetConfig(daily_token_budget=20000, requests_per_day=100),
        )
        self.agent_ledger = AgentLedger(Path(self.tmp.name) / "agent.sqlite3")
        self.runner = AgentRunner(
            self.agent_ledger, usage_ledger=self.usage_ledger, providers=providers
        )
        self.addAsyncCleanup(self.runner.close)

    async def test_bounded_coding_assistant_workflow(self):
        with patch.dict(os.environ, {"AI_PROVIDER": "mock"}):
            run = self.runner.start(
                AgentRunRequest(
                    goal="Review this function for edge cases",
                    code_context="def parse(x):\n    return int(x)\n",
                    max_steps=6,
                    max_tokens=4000,
                )
            )
            for _ in range(50):
                current = self.agent_ledger.get_run(run.id)
                if current.status in {"completed", "failed", "cancelled"}:
                    break
                await asyncio.sleep(0.02)

        done = self.agent_ledger.get_run(run.id)
        self.assertEqual(done.status, "completed")
        self.assertLessEqual(len(done.steps), 6)
        self.assertGreater(done.tokens_used, 0)
        self.assertIn("Self-Review:", done.final_output or "")

    async def test_human_approval_gate_and_rejection(self):
        with patch.dict(os.environ, {"AI_PROVIDER": "mock"}):
            run = self.runner.start(
                AgentRunRequest(
                    goal="Analyze deployment config",
                    max_steps=4,
                    max_tokens=4000,
                    require_approval=True,
                )
            )
            for _ in range(40):
                current = self.agent_ledger.get_run(run.id)
                if current.status == "awaiting_approval":
                    break
                await asyncio.sleep(0.02)
            self.assertEqual(self.agent_ledger.get_run(run.id).status, "awaiting_approval")
            self.runner.approve(run.id, False)
            for _ in range(40):
                current = self.agent_ledger.get_run(run.id)
                if current.status != "awaiting_approval":
                    break
                await asyncio.sleep(0.02)
        self.assertEqual(self.agent_ledger.get_run(run.id).status, "cancelled")

    async def test_agent_api_endpoints(self):
        prev_runner = getattr(app.state, "agent_runner", None)
        prev_usage = getattr(app.state, "usage_ledger", None)
        app.state.agent_runner = self.runner
        app.state.usage_ledger = self.usage_ledger
        self.addCleanup(
            lambda: (
                setattr(app.state, "agent_runner", prev_runner),
                setattr(app.state, "usage_ledger", prev_usage),
            )
        )
        client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
        self.addAsyncCleanup(client.aclose)

        tools = (await client.get("/agent/tools")).json()
        self.assertGreaterEqual(len(tools), 4)

        with patch.dict(os.environ, {"AI_PROVIDER": "mock"}):
            res = await client.post("/agent/runs", json={"goal": "Check error handling", "max_steps": 4})
            self.assertEqual(res.status_code, 202)
            run_id = res.json()["id"]
            for _ in range(40):
                fetched = (await client.get(f"/agent/runs/{run_id}")).json()
                if fetched["status"] in {"completed", "failed", "cancelled"}:
                    break
                await asyncio.sleep(0.02)
        self.assertEqual(fetched["status"], "completed")
