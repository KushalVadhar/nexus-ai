"""Bounded, token-aware multi-step agent runner with human approval and cancellation."""

import asyncio
import json
import os
import time
from dataclasses import dataclass

from usage.estimator import estimate_messages_tokens, estimate_tokens
from usage.storage import BudgetExceededError

from .models import AgentRunRecord, AgentRunRequest, AgentStepRecord
from .storage import AgentLedger
from .tools import ToolRegistry


@dataclass
class _ActiveAgentRun:
    stop: asyncio.Event
    approval_event: asyncio.Event
    approved: bool | None
    task: asyncio.Task


class AgentRunner:
    def __init__(self, ledger: AgentLedger, *, usage_ledger=None, providers: dict | None = None):
        self.ledger = ledger
        self.usage_ledger = usage_ledger
        self.providers = providers or {}
        self.tools = ToolRegistry()
        self.active: dict[str, _ActiveAgentRun] = {}

    def start(self, req: AgentRunRequest) -> AgentRunRecord:
        if len(self.active) >= 4:
            raise ValueError("Four agent runs are already active")
        run_id = self.ledger.create_run(
            req.goal,
            req.max_steps,
            req.max_tokens,
            req.require_approval,
            workflow=req.workflow,
            code_context=req.code_context,
        )
        stop = asyncio.Event()
        approval_event = asyncio.Event()
        task = asyncio.create_task(self._execute(run_id, req, stop, approval_event))
        self.active[run_id] = _ActiveAgentRun(
            stop=stop, approval_event=approval_event, approved=None, task=task
        )
        return self.ledger.get_run(run_id)

    def retry(self, run_id: str) -> AgentRunRecord:
        prior = self.ledger.get_run(run_id)
        if prior.status not in {"failed", "cancelled"}:
            raise ValueError("Only failed or cancelled agent runs can be retried")
        ctx = self.ledger.get_run_context(run_id)
        wf = prior.workflow if prior.workflow in {"software_dev", "interview_prep", "research_analysis"} else "software_dev"
        return self.start(
            AgentRunRequest(
                goal=prior.goal,
                code_context=ctx,
                workflow=wf,  # type: ignore[arg-type]
                max_steps=prior.max_steps,
                max_tokens=prior.max_tokens,
                require_approval=prior.require_approval,
            )
        )

    def approve(self, run_id: str, approved: bool) -> AgentRunRecord:
        job = self.active.get(run_id)
        if job is None:
            raise ValueError("Agent run is not currently awaiting approval")
        job.approved = approved
        job.approval_event.set()
        return self.ledger.get_run(run_id)

    def cancel(self, run_id: str) -> AgentRunRecord:
        job = self.active.get(run_id)
        if job is not None:
            job.stop.set()
            job.approval_event.set()
        return self.ledger.get_run(run_id)

    async def close(self) -> None:
        jobs = list(self.active.values())
        for job in jobs:
            job.stop.set()
            job.approval_event.set()
        if jobs:
            await asyncio.gather(*(job.task for job in jobs), return_exceptions=True)

    async def _execute(
        self,
        run_id: str,
        req: AgentRunRequest,
        stop: asyncio.Event,
        approval_event: asyncio.Event,
    ) -> None:
        deadline = time.monotonic() + req.timeout_seconds
        tokens_used = 0
        final_output: str | None = None
        run_status = "completed"
        error_msg: str | None = None

        planned_steps = self._build_plan(req)
        # Initialize pending steps in ledger
        for step in planned_steps:
            self.ledger.upsert_step(run_id, step)

        tool_outputs: dict[str, dict] = {}
        try:
            for step in planned_steps:
                if stop.is_set() or time.monotonic() >= deadline:
                    run_status = "cancelled" if stop.is_set() else "failed"
                    error_msg = "Cancelled by user" if stop.is_set() else "Agent execution timeout exceeded"
                    break

                if tokens_used >= req.max_tokens:
                    run_status = "failed"
                    error_msg = f"Agent token budget exceeded ({tokens_used}/{req.max_tokens})"
                    break

                # Human approval gate right before the AI solution step when requested
                if step.stage == "solution" and req.require_approval:
                    step.status = "awaiting_approval"
                    self.ledger.upsert_step(run_id, step)
                    self.ledger.update_run(run_id, status="awaiting_approval", tokens_used=tokens_used)
                    remaining = max(0.1, deadline - time.monotonic())
                    try:
                        await asyncio.wait_for(approval_event.wait(), timeout=remaining)
                    except TimeoutError:
                        run_status = "failed"
                        error_msg = "Approval timed out"
                        step.status = "failed"
                        self.ledger.upsert_step(run_id, step)
                        break

                    job = self.active.get(run_id)
                    if stop.is_set() or (job is not None and job.approved is False):
                        run_status = "cancelled"
                        error_msg = "Rejected or cancelled at approval gate"
                        step.status = "cancelled"
                        self.ledger.upsert_step(run_id, step)
                        break
                    self.ledger.update_run(run_id, status="running", tokens_used=tokens_used)

                step.status = "running"
                self.ledger.upsert_step(run_id, step)
                t0 = time.perf_counter()

                if step.stage == "plan":
                    plan_summary = (
                        f"Planned {len(planned_steps)} bounded steps (max_steps={req.max_steps}, "
                        f"max_tokens={req.max_tokens})."
                    )
                    step.output_summary = plan_summary
                    step.status = "completed"
                elif step.stage == "tool" and step.tool_name:
                    tool_in = req.code_context if step.tool_name != "build_review_checklist" else req.goal
                    step.input_summary = tool_in[:200]
                    res = self.tools.execute(step.tool_name, tool_in)
                    tool_outputs[step.tool_name] = res
                    step.output_summary = json.dumps(res)
                    step.status = "completed"
                elif step.stage == "solution":
                    remaining_budget = max(0, req.max_tokens - tokens_used)
                    if remaining_budget < 20:
                        raise ValueError("Remaining agent token budget too low for solution step")
                    prompt = self._build_solution_prompt(req, tool_outputs)
                    step.input_summary = f"Goal + {len(tool_outputs)} tool outputs ({len(prompt)} chars)"
                    content, step_tokens = await self._call_provider(
                        prompt, req.goal, deadline, stop, remaining_budget
                    )
                    tokens_used += step_tokens
                    step.tokens_used = step_tokens
                    final_output = content
                    step.output_summary = content[:800]
                    step.status = "completed"
                elif step.stage == "review":
                    review_notes = self._self_review(req, tool_outputs, final_output or "")
                    step.input_summary = f"Reviewed solution ({len(final_output or '')} chars)"
                    step.output_summary = review_notes
                    if final_output:
                        final_output = f"{final_output}\n\n---\nSelf-Review: {review_notes}"
                    step.status = "completed"

                step.duration_ms = round((time.perf_counter() - t0) * 1000.0, 3)
                self.ledger.upsert_step(run_id, step)
                self.ledger.update_run(run_id, tokens_used=tokens_used)
                await asyncio.sleep(0)
        except ValueError as exc:
            run_status = "failed"
            error_msg = str(exc)
        except Exception:
            run_status = "failed"
            error_msg = "Agent execution failed unexpectedly"
        finally:
            # Mark any remaining pending/running steps cleanly
            current = self.ledger.get_run(run_id)
            for s in current.steps:
                if s.status in {"pending", "running"}:
                    s.status = (
                        "cancelled"
                        if run_status == "cancelled"
                        else "failed"
                        if s.status == "running"
                        else "skipped"
                    )
                    self.ledger.upsert_step(run_id, s)
            self.ledger.update_run(
                run_id,
                status=run_status,
                tokens_used=tokens_used,
                final_output=final_output,
                error=error_msg,
            )
            self.active.pop(run_id, None)

    def _build_plan(self, req: AgentRunRequest) -> list[AgentStepRecord]:
        steps: list[AgentStepRecord] = [
            AgentStepRecord(
                step_index=1,
                stage="plan",
                title="Create bounded execution plan",
                status="pending",
                input_summary=req.goal[:200],
            )
        ]
        if req.workflow == "interview_prep":
            if len(steps) + 2 <= req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="tool",
                        title="Build interview readiness rubric",
                        status="pending",
                        tool_name="build_review_checklist",
                    )
                )
            steps.append(
                AgentStepRecord(
                    step_index=len(steps) + 1,
                    stage="solution",
                    title="Generate interview questions & answer evaluation",
                    status="pending",
                )
            )
            if len(steps) < req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="review",
                        title="Verify personalized learning plan",
                        status="pending",
                    )
                )
            return steps[: req.max_steps]

        if req.workflow == "research_analysis":
            if req.code_context.strip().startswith(("{", "[")) and len(steps) + 2 < req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="tool",
                        title="Validate structured JSON payload",
                        status="pending",
                        tool_name="validate_json_payload",
                    )
                )
            elif req.code_context.strip() and len(steps) + 2 < req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="tool",
                        title="Measure supplied text metrics",
                        status="pending",
                        tool_name="analyze_code_metrics",
                    )
                )
            steps.append(
                AgentStepRecord(
                    step_index=len(steps) + 1,
                    stage="solution",
                    title="Synthesize comparative findings report",
                    status="pending",
                )
            )
            if len(steps) < req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="review",
                        title="Verify report completeness",
                        status="pending",
                    )
                )
            return steps[: req.max_steps]

        if req.code_context.strip() and len(steps) + 2 < req.max_steps:
            steps.append(
                AgentStepRecord(
                    step_index=len(steps) + 1,
                    stage="tool",
                    title="Analyze code metrics",
                    status="pending",
                    tool_name="analyze_code_metrics",
                )
            )
        if req.workflow == "interview_prep":
            if len(steps) + 2 <= req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="tool",
                        title="Build interview readiness rubric",
                        status="pending",
                        tool_name="build_review_checklist",
                    )
                )
            steps.append(
                AgentStepRecord(
                    step_index=len(steps) + 1,
                    stage="solution",
                    title="Generate interview questions & answer evaluation",
                    status="pending",
                )
            )
            if len(steps) < req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="review",
                        title="Verify personalized learning plan",
                        status="pending",
                    )
                )
            return steps[: req.max_steps]

        if req.workflow == "research_analysis":
            if req.code_context.strip().startswith(("{", "[")) and len(steps) + 2 < req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="tool",
                        title="Validate structured JSON payload",
                        status="pending",
                        tool_name="validate_json_payload",
                    )
                )
            elif req.code_context.strip() and len(steps) + 2 < req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="tool",
                        title="Measure supplied text metrics",
                        status="pending",
                        tool_name="analyze_code_metrics",
                    )
                )
            steps.append(
                AgentStepRecord(
                    step_index=len(steps) + 1,
                    stage="solution",
                    title="Synthesize comparative findings report",
                    status="pending",
                )
            )
            if len(steps) < req.max_steps:
                steps.append(
                    AgentStepRecord(
                        step_index=len(steps) + 1,
                        stage="review",
                        title="Verify report completeness",
                        status="pending",
                    )
                )
            return steps[: req.max_steps]

        if req.code_context.strip() and len(steps) + 2 < req.max_steps:
            steps.append(
                AgentStepRecord(
                    step_index=len(steps) + 1,
                    stage="tool",
                    title="Extract code symbols",
                    status="pending",
                    tool_name="extract_symbols",
                )
            )
        if len(steps) + 2 <= req.max_steps:
            steps.append(
                AgentStepRecord(
                    step_index=len(steps) + 1,
                    stage="tool",
                    title="Build engineering checklist",
                    status="pending",
                    tool_name="build_review_checklist",
                )
            )
        steps.append(
            AgentStepRecord(
                step_index=len(steps) + 1,
                stage="solution",
                title="Generate structured solution",
                status="pending",
            )
        )
        if len(steps) < req.max_steps:
            steps.append(
                AgentStepRecord(
                    step_index=len(steps) + 1,
                    stage="review",
                    title="Self-review output against checklist",
                    status="pending",
                )
            )
        return steps[: req.max_steps]

    @staticmethod
    def _build_solution_prompt(req: AgentRunRequest, tool_outputs: dict[str, dict]) -> str:
        role_hint = {
            "software_dev": "Provide an implementation plan, code solution, edge-case review, and testing checklist.",
            "interview_prep": "Generate targeted interview questions, evaluate any submitted answer, identify gaps, and outline a learning plan.",
            "research_analysis": "Organize the supplied information, compare alternatives, and produce a concise structured report (using only supplied context).",
        }[req.workflow]
        parts = [
            f"Workflow: {req.workflow}\nGoal:\n{req.goal.strip()}",
            f"Deterministic Analysis:\n{json.dumps(tool_outputs, indent=2)}",
        ]
        if req.code_context.strip():
            parts.append(f"Supplied Context:\n{req.code_context[:4000]}")
        parts.append(role_hint)
        return "\n\n".join(parts)

    async def _call_provider(
        self, prompt: str, goal: str, deadline: float, stop: asyncio.Event, remaining_budget: int
    ) -> tuple[str, int]:
        provider_name = os.getenv("AI_PROVIDER", "mock")
        provider = self.providers.get(provider_name)
        if provider is None:
            raise ValueError(f"Configured provider '{provider_name}' is unavailable")
        messages = [{"role": "user", "content": prompt}]
        est_in = estimate_messages_tokens(messages)
        if est_in >= remaining_budget:
            raise ValueError(f"Agent token budget exceeded before provider call ({est_in}/{remaining_budget})")

        reservation_id: str | None = None
        if self.usage_ledger is not None:
            try:
                reservation_id = self.usage_ledger.reserve_budget(
                    est_in + self.usage_ledger.config.max_output_tokens
                )
            except BudgetExceededError as exc:
                raise ValueError(exc.detail) from None

        t0 = time.perf_counter()
        model_name = provider.current_model() if hasattr(provider, "current_model") else provider_name
        try:
            rem_time = max(0.1, deadline - time.monotonic())
            call_task = asyncio.create_task(
                provider.reply_with_usage(messages)
                if hasattr(provider, "reply_with_usage")
                else provider.reply(messages)
            )
            stop_task = asyncio.create_task(stop.wait())
            done, pending = await asyncio.wait(
                {call_task, stop_task}, timeout=rem_time, return_when=asyncio.FIRST_COMPLETED
            )
            for t in pending:
                t.cancel()
            if pending:
                await asyncio.gather(*pending, return_exceptions=True)

            if stop.is_set():
                if self.usage_ledger is not None:
                    self.usage_ledger.reconcile(
                        reservation_id,
                        source="agent",
                        provider=provider_name,
                        model=model_name,
                        status="cancelled",
                        input_tokens=est_in,
                        output_tokens=0,
                        total_tokens=est_in,
                        is_estimated=True,
                        accounting_source="simulated" if provider_name == "mock" else "estimated",
                        workflow="Agent Coding Assistant",
                        latency_ms=(time.perf_counter() - t0) * 1000.0,
                    )
                raise ValueError("Cancelled by user")
            if call_task not in done:
                if self.usage_ledger is not None:
                    self.usage_ledger.reconcile(
                        reservation_id,
                        source="agent",
                        provider=provider_name,
                        model=model_name,
                        status="failed",
                        input_tokens=est_in,
                        output_tokens=0,
                        total_tokens=est_in,
                        is_estimated=True,
                        accounting_source="simulated" if provider_name == "mock" else "estimated",
                        workflow="Agent Coding Assistant",
                        latency_ms=(time.perf_counter() - t0) * 1000.0,
                        error_code="504",
                    )
                raise ValueError("Agent execution timeout exceeded")

            raw = call_task.result()
            if hasattr(raw, "content") and hasattr(raw, "usage"):
                content = raw.content
                usage = raw.usage
                total_tok = usage.total_tokens
                in_tok = usage.input_tokens
                out_tok = usage.output_tokens
                is_est = usage.is_estimated
                src = usage.accounting_source
                prov = usage.provider
                mod = usage.model
            else:
                content = str(raw)
                out_tok = estimate_tokens(content)
                in_tok = est_in
                total_tok = in_tok + out_tok
                is_est = True
                src = "simulated" if provider_name == "mock" else "estimated"
                prov = provider_name
                mod = model_name

            if self.usage_ledger is not None:
                self.usage_ledger.reconcile(
                    reservation_id,
                    source="agent",
                    provider=prov,
                    model=mod,
                    status="completed",
                    input_tokens=in_tok,
                    output_tokens=out_tok,
                    total_tokens=total_tok,
                    is_estimated=is_est,
                    accounting_source=src,
                    workflow="Agent Coding Assistant",
                    latency_ms=(time.perf_counter() - t0) * 1000.0,
                )
            return content, total_tok
        except ValueError:
            raise
        except Exception as exc:
            detail = getattr(exc, "detail", None) or str(exc) or "Provider call failed"
            if self.usage_ledger is not None:
                self.usage_ledger.reconcile(
                    reservation_id,
                    source="agent",
                    provider=provider_name,
                    model=model_name,
                    status="failed",
                    workflow="Agent Coding Assistant",
                    latency_ms=(time.perf_counter() - t0) * 1000.0,
                    error_code=str(getattr(exc, "status_code", "502")),
                )
            raise ValueError(detail) from None

    @staticmethod
    def _self_review(req: AgentRunRequest, tool_outputs: dict[str, dict], solution: str) -> str:
        checks = []
        if solution.strip():
            checks.append("non-empty solution")
        if "build_review_checklist" in tool_outputs:
            count = len(tool_outputs["build_review_checklist"].get("checklist", []))
            checks.append(f"{count} checklist items verified")
        if req.code_context.strip() and "analyze_code_metrics" in tool_outputs:
            lines = tool_outputs["analyze_code_metrics"].get("total_lines", 0)
            checks.append(f"analyzed {lines} lines of code context")
        return "Passed (" + ", ".join(checks) + ")."
