import asyncio
import json
import os
import time
from dataclasses import dataclass

from usage.estimator import estimate_messages_tokens, estimate_tokens
from usage.storage import BudgetExceededError

from .graph import Graph, Node
from .storage import Ledger

MAX_TEXT = 8000


def evaluate(node: Node, text: str) -> tuple[str, dict]:
    if len(text) > MAX_TEXT:
        raise ValueError("Combined node input exceeds 8000 characters")
    details = {}
    if node.kind == "deduplicate":
        lines = text.splitlines()
        unique = list(dict.fromkeys(lines))
        details["removed_lines"] = len(lines) - len(unique)
        text = "\n".join(unique)
    elif node.kind == "prompt":
        text = node.template.replace("{input}", text)
    elif node.kind == "mock_llm":
        todo_count = text.upper().count("TODO")
        text = f"Mock review · {len(text.splitlines())} lines inspected; {todo_count} TODO markers."
    elif node.kind == "transform":
        try:
            text = json.dumps(json.loads(text), sort_keys=True, indent=2, allow_nan=False)
        except (ValueError, RecursionError):
            raise ValueError("Transformer requires valid JSON") from None
    elif node.kind == "condition":
        text = "true" if node.required_text in text else "false"
    elif node.kind == "validate" and node.required_text not in text:
        raise ValueError("Required text missing from node input")
    if len(text) > MAX_TEXT:
        raise ValueError("Node output exceeds 8000 characters")
    return text, details


@dataclass
class Running:
    stop: asyncio.Event
    task: asyncio.Task


@dataclass
class Checkpoint:
    parent: str
    node: str
    prefix: dict[str, dict]
    replacement: str | None = None
    fail_at: str | None = None


def checkpoint(ledger, parent, graph, node, replacement, fail_at):
    order = graph.order()
    if node not in order or node == order[-1]:
        raise ValueError("Select a completed step before the final output")
    split = order.index(node) + 1
    kinds = {n.id: n.kind for n in graph.nodes}
    if any(kinds[key] == "llm" for key in order[split:]):
        raise ValueError("Choose a checkpoint after all live model steps")
    if fail_at and fail_at not in order[split:]:
        raise ValueError("Choose a downstream step for failure injection")
    if kinds[node] == "condition" and replacement not in (None, "true", "false"):
        raise ValueError("A condition output must be true or false")
    latest = {e["node"]: e for e in ledger.events(parent)}
    prefix = {}
    for key in order[:split]:
        event = latest.get(key)
        if event and event["status"] == "completed" and "output" in event["data"]:
            prefix[key] = {"output": event["data"]["output"]}
        elif key != node and event and event["status"] == "skipped" and event["data"].get("reason") == "Branch not selected":
            prefix[key] = {"reason": "Branch not selected"}
        else:
            raise ValueError("Choose a completed checkpoint before the first failure")
    return Checkpoint(parent, node, prefix, replacement, fail_at)


class Engine:
    def __init__(self, ledger: Ledger, usage_ledger=None, providers: dict | None = None):
        self.ledger = ledger
        self.usage_ledger = usage_ledger
        self.providers = providers or {}
        self.active: dict[str, Running] = {}

    def start(self, key, version, graph: Graph, text: str, timeout: int, branch: Checkpoint | None = None):
        if len(self.active) >= 4:
            raise ValueError("Four simulations are already running")
        metadata = {"mode": "provider" if any(n.kind == "llm" for n in graph.nodes) else "simulation"}
        if branch:
            metadata.update(mode="continuation", parent=branch.parent, checkpoint=branch.node,
                            overridden=branch.replacement is not None, fail_at=branch.fail_at)
        run_id = self.ledger.start(key, version, metadata)
        stop = asyncio.Event()
        task = asyncio.create_task(self._execute(run_id, graph, text, stop, timeout, branch))
        self.active[run_id] = Running(stop, task)
        return run_id

    async def close(self):
        jobs = list(self.active.values())
        for job in jobs:
            job.stop.set()
        await asyncio.gather(*(job.task for job in jobs))

    async def _execute(self, run_id, graph, initial, stop, timeout, branch):
        event = lambda node, state, data: self.ledger.event(run_id, node, state, data)
        parents = graph.dependencies()
        incoming = {node.id: [] for node in graph.nodes}
        for edge in graph.edges:
            incoming[edge.target].append(edge)
        inactive = set()
        outputs = {}
        nodes = {node.id: node for node in graph.nodes}
        order = graph.order()
        states = {key: "pending" for key in order}
        end = time.monotonic() + timeout
        run_state, reason = "completed", ""
        try:
            for key in order:
                event(key, "pending", {})
            for key in order:
                if stop.is_set() or time.monotonic() >= end:
                    run_state = "cancelled" if stop.is_set() else "failed"
                    reason = "Cancellation requested" if stop.is_set() else "Run deadline exceeded"
                    break
                if branch and key in branch.prefix:
                    data = dict(branch.prefix[key], reused=True)
                    if "output" in data:
                        if key == branch.node and branch.replacement is not None:
                            data.update(output=branch.replacement, overridden=True, reused=False)
                        outputs[key] = data["output"]
                        states[key] = "completed"
                    else:
                        inactive.add(key)
                        states[key] = "skipped"
                    event(key, states[key], data)
                    continue
                if any(states[p] != "completed" and p not in inactive for p in parents[key]):
                    states[key] = "skipped"
                    event(key, "skipped", {"reason": "Dependency failed"})
                    continue
                active = [edge.source for edge in incoming[key] if edge.source not in inactive and
                          (edge.outlet == "out" or outputs[edge.source] == edge.outlet)]
                if incoming[key] and not active:
                    inactive.add(key)
                    states[key] = "skipped"
                    event(key, "skipped", {"reason": "Branch not selected"})
                    continue
                value = "\n".join(outputs[p] for p in active) if active else initial
                event(key, "running", {"input": value[:MAX_TEXT]})
                states[key] = "running"
                started = time.perf_counter()
                try:
                    if branch and key == branch.fail_at:
                        raise ValueError("Injected failure for evaluation")
                    # Simulated provider latency gives clients a cancellable async boundary.
                    if nodes[key].kind == "mock_llm":
                        try:
                            await asyncio.wait_for(stop.wait(), timeout=.12)
                        except TimeoutError:
                            pass
                        if stop.is_set() or time.monotonic() >= end:
                            run_state = "cancelled" if stop.is_set() else "failed"
                            reason = "Cancellation requested" if stop.is_set() else "Run deadline exceeded"
                            break
                        result, details = evaluate(nodes[key], value)
                        if self.usage_ledger is not None:
                            in_est = estimate_tokens(value)
                            out_est = estimate_tokens(result)
                            self.usage_ledger.reconcile(
                                None,
                                source="studio",
                                provider="mock",
                                model="mock-deterministic",
                                status="completed",
                                input_tokens=in_est,
                                output_tokens=out_est,
                                total_tokens=in_est + out_est,
                                is_estimated=True,
                                accounting_source="simulated",
                                workflow=graph.name,
                                latency_ms=(time.perf_counter() - started) * 1000.0,
                            )
                            details["usage"] = {
                                "input_tokens": in_est,
                                "output_tokens": out_est,
                                "total_tokens": in_est + out_est,
                                "is_estimated": True,
                                "accounting_source": "simulated",
                            }
                    elif nodes[key].kind == "llm":
                        result, details = await self._execute_llm(nodes[key], value, graph.name, stop, end, started)
                    else:
                        if stop.is_set() or time.monotonic() >= end:
                            run_state = "cancelled" if stop.is_set() else "failed"
                            reason = "Cancellation requested" if stop.is_set() else "Run deadline exceeded"
                            break
                        result, details = evaluate(nodes[key], value)
                        if nodes[key].kind == "deduplicate":
                            saved_tok = max(0, estimate_tokens(value) - estimate_tokens(result))
                            details["estimated_tokens_saved"] = saved_tok
                    outputs[key] = result
                    states[key] = "completed"
                    event(key, "completed", {"output": result, "duration_ms": round((time.perf_counter()-started)*1000, 3), **details})
                except ValueError as error:
                    states[key] = "failed"
                    run_state, reason = "failed", str(error)
                    event(key, "failed", {"reason": reason})
                await asyncio.sleep(0)
        except Exception:
            run_state, reason = "failed", "Internal simulation error"
        finally:
            try:
                for key, state in states.items():
                    if state in {"pending", "running"}:
                        final = "cancelled" if run_state == "cancelled" else "failed" if state == "running" else "skipped"
                        event(key, final, {"reason": reason})
                event(None, run_state, {"reason": reason} if reason else {})
            finally:
                self.active.pop(run_id, None)

    async def _execute_llm(
        self, node: Node, value: str, workflow_name: str, stop: asyncio.Event, end: float, started: float
    ) -> tuple[str, dict]:
        if len(value) > MAX_TEXT:
            raise ValueError("Combined node input exceeds 8000 characters")
        provider_name = os.getenv("AI_PROVIDER", "mock")
        provider = self.providers.get(provider_name)
        if provider is None:
            raise ValueError(f"Configured provider '{provider_name}' is unavailable")
        messages = [{"role": "user", "content": value}]
        est_in = estimate_messages_tokens(messages)
        reservation_id: str | None = None
        if self.usage_ledger is not None:
            try:
                reservation_id = self.usage_ledger.reserve_budget(
                    est_in + self.usage_ledger.config.max_output_tokens
                )
            except BudgetExceededError as exc:
                raise ValueError(exc.detail) from None

        remaining = max(0.1, end - time.monotonic())
        model_name = provider.current_model() if hasattr(provider, "current_model") else provider_name
        try:
            call_task = asyncio.create_task(
                provider.reply_with_usage(messages)
                if hasattr(provider, "reply_with_usage")
                else provider.reply(messages)
            )
            stop_task = asyncio.create_task(stop.wait())
            done, pending = await asyncio.wait(
                {call_task, stop_task}, timeout=remaining, return_when=asyncio.FIRST_COMPLETED
            )
            for task in pending:
                task.cancel()
            if pending:
                await asyncio.gather(*pending, return_exceptions=True)

            if stop.is_set():
                if self.usage_ledger is not None:
                    self.usage_ledger.reconcile(
                        reservation_id,
                        source="studio",
                        provider=provider_name,
                        model=model_name,
                        status="cancelled",
                        input_tokens=est_in,
                        output_tokens=0,
                        total_tokens=est_in,
                        is_estimated=True,
                        accounting_source="simulated" if provider_name == "mock" else "estimated",
                        workflow=workflow_name,
                        latency_ms=(time.perf_counter() - started) * 1000.0,
                    )
                raise ValueError("Cancellation requested")
            if call_task not in done:
                if self.usage_ledger is not None:
                    self.usage_ledger.reconcile(
                        reservation_id,
                        source="studio",
                        provider=provider_name,
                        model=model_name,
                        status="failed",
                        input_tokens=est_in,
                        output_tokens=0,
                        total_tokens=est_in,
                        is_estimated=True,
                        accounting_source="simulated" if provider_name == "mock" else "estimated",
                        workflow=workflow_name,
                        latency_ms=(time.perf_counter() - started) * 1000.0,
                        error_code="504",
                    )
                raise ValueError("Run deadline exceeded")

            raw = call_task.result()
            if hasattr(raw, "content") and hasattr(raw, "usage"):
                content = raw.content[:MAX_TEXT]
                usage = raw.usage
            else:
                content = str(raw)[:MAX_TEXT]
                out_est = estimate_tokens(content)
                usage = type(
                    "U",
                    (),
                    {
                        "input_tokens": est_in,
                        "output_tokens": out_est,
                        "total_tokens": est_in + out_est,
                        "is_estimated": True,
                        "accounting_source": "simulated" if provider_name == "mock" else "estimated",
                        "provider": provider_name,
                        "model": model_name,
                    },
                )()

            if self.usage_ledger is not None:
                self.usage_ledger.reconcile(
                    reservation_id,
                    source="studio",
                    provider=usage.provider,
                    model=usage.model,
                    status="completed",
                    input_tokens=usage.input_tokens,
                    output_tokens=usage.output_tokens,
                    total_tokens=usage.total_tokens,
                    is_estimated=usage.is_estimated,
                    accounting_source=usage.accounting_source,
                    workflow=workflow_name,
                    latency_ms=(time.perf_counter() - started) * 1000.0,
                )
            return content, {
                "usage": {
                    "input_tokens": usage.input_tokens,
                    "output_tokens": usage.output_tokens,
                    "total_tokens": usage.total_tokens,
                    "is_estimated": usage.is_estimated,
                    "accounting_source": usage.accounting_source,
                    "provider": usage.provider,
                    "model": usage.model,
                }
            }
        except ValueError:
            raise
        except Exception as exc:
            detail = getattr(exc, "detail", None) or str(exc) or "Provider call failed"
            if self.usage_ledger is not None:
                self.usage_ledger.reconcile(
                    reservation_id,
                    source="studio",
                    provider=provider_name,
                    model=model_name,
                    status="failed",
                    workflow=workflow_name,
                    latency_ms=(time.perf_counter() - started) * 1000.0,
                    error_code=str(getattr(exc, "status_code", "502")),
                )
            raise ValueError(detail) from None
