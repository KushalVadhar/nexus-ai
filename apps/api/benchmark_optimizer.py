"""Reproducible benchmark suite for Nexus AI's TokenOptimizer across 7 scenarios."""

import asyncio
import json
import sys
import time

from optimizer import OptimizationConfig, TokenOptimizer
from providers import MockProvider


def build_scenarios() -> dict[str, tuple[list[dict[str, str]], str | None]]:
    return {
        "short_conversation": (
            [
                {"role": "user", "content": "What is a read-through cache?"},
                {"role": "assistant", "content": "A cache that loads missing entries from the backing store."},
                {"role": "user", "content": "Give one trade-off."},
            ],
            None,
        ),
        "long_conversation": (
            [
                {
                    "role": "user" if i % 2 == 0 else "assistant",
                    "content": f"Turn {i}: Discussing architecture decision #{i} with constraints and notes. " * 22,
                }
                for i in range(18)
            ]
            + [{"role": "user", "content": "Summarize our final database choice."}],
            None,
        ),
        "coding_question": (
            [
                {
                    "role": "user",
                    "content": "def retry(fn):   \n\n\n\n    return fn()   \n" * 18,
                },
                {"role": "assistant", "content": "Consider exponential backoff and jitter."},
                {"role": "user", "content": "Show a 5-line Python example."},
            ],
            None,
        ),
        "repeated_instructions": (
            [
                {"role": "user", "content": "Always respond in concise bullet points."},
                {"role": "assistant", "content": "Understood."},
                {"role": "user", "content": "Always respond in concise bullet points."},
                {"role": "assistant", "content": "Understood."},
                {"role": "user", "content": "List three HTTP 429 mitigation strategies."},
            ],
            None,
        ),
        "multi_step_task": (
            [
                {
                    "role": "user",
                    "content": "Step 1: Validate graph.\n==========\nStep 2: Execute nodes.\n" * 10,
                },
                {"role": "assistant", "content": "Step 1 and Step 2 complete."},
                {"role": "user", "content": "Proceed to Step 3: Persist audit trail."},
            ],
            "Draft a Reply",
        ),
        "technical_docs": (
            [
                {
                    "role": "user",
                    "content": "Section A: API Contract\n" + ("Endpoint accepts JSON payload.\n" * 45),
                },
                {"role": "assistant", "content": "Reviewed Section A."},
                {"role": "user", "content": "What is the max payload size?"},
            ],
            None,
        ),
        "productivity_workflow": (
            [
                {
                    "role": "user",
                    "content": "Summarize the text in three concise bullet points.\n\n"
                    + ("Mira will deliver the API spec on Friday. Sam runs tests Monday.\n" * 16),
                }
            ],
            "Summarize Text",
        ),
    }


async def run_benchmarks() -> list[dict]:
    provider = MockProvider()
    scenarios = build_scenarios()
    results: list[dict] = []

    for name, (messages, workflow) in scenarios.items():
        latest_expected = messages[-1]["content"].strip()
        for mode in ("unoptimized", "fast", "balanced", "deep"):
            if mode == "unoptimized":
                t0 = time.perf_counter()
                res = await provider.reply_with_usage(messages)
                lat = round((time.perf_counter() - t0) * 1000.0, 3)
                results.append(
                    {
                        "scenario": name,
                        "mode": mode,
                        "input_tokens_est": res.usage.input_tokens,
                        "output_tokens_est": res.usage.output_tokens,
                        "tokens_saved_est": 0,
                        "reduction_pct": 0.0,
                        "optimizer_ms": 0.0,
                        "provider_ms": lat,
                        "latest_preserved": True,
                    }
                )
            else:
                opt = TokenOptimizer(OptimizationConfig.for_mode(mode)).optimize(messages, workflow=workflow)
                t0 = time.perf_counter()
                res = await provider.reply_with_usage(opt.messages)
                lat = round((time.perf_counter() - t0) * 1000.0, 3)
                results.append(
                    {
                        "scenario": name,
                        "mode": mode,
                        "input_tokens_est": opt.optimized_input_tokens,
                        "output_tokens_est": res.usage.output_tokens,
                        "tokens_saved_est": opt.tokens_saved,
                        "reduction_pct": opt.reduction_pct,
                        "optimizer_ms": opt.latency_ms,
                        "provider_ms": lat,
                        "latest_preserved": opt.messages[-1]["content"] == latest_expected,
                    }
                )
    return results


def main() -> None:
    rows = asyncio.run(run_benchmarks())
    if "--json" in sys.argv:
        print(json.dumps(rows, indent=2))
        return
    print(f"{'Scenario':<22} {'Mode':<11} {'InTok':>6} {'Saved':>6} {'Red%':>6} {'OptMs':>7} {'Keep':>5}")
    print("-" * 70)
    for r in rows:
        print(
            f"{r['scenario']:<22} {r['mode']:<11} {r['input_tokens_est']:>6} "
            f"{r['tokens_saved_est']:>6} {r['reduction_pct']:>6.1f} {r['optimizer_ms']:>7.3f} "
            f"{str(r['latest_preserved']):>5}"
        )


if __name__ == "__main__":
    main()
