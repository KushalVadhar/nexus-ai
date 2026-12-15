"""FastAPI router for bounded agent execution, approval, and audit history."""

import os
from pathlib import Path
from uuid import UUID

from fastapi import APIRouter, HTTPException, Request

from .models import AgentApprovalRequest, AgentRunRecord, AgentRunRequest
from .runner import AgentRunner
from .storage import AgentLedger

router = APIRouter(prefix="/agent", tags=["Agentic AI"])


def get_agent_runner(request: Request) -> AgentRunner:
    runner = getattr(request.app.state, "agent_runner", None)
    if runner is None:
        from providers import GeminiProvider, MockProvider, OpenAIProvider
        from usage.routes import get_usage_ledger

        path = Path(
            os.getenv("NEXUS_AGENT_DB", Path(__file__).resolve().parent.parent / ".local" / "agent.sqlite3")
        )
        providers = getattr(
            request.app.state,
            "providers",
            {"mock": MockProvider(), "openai": OpenAIProvider(), "gemini": GeminiProvider()},
        )
        runner = AgentRunner(AgentLedger(path), usage_ledger=get_usage_ledger(request), providers=providers)
        request.app.state.agent_runner = runner
    return runner


@router.get("/tools")
def list_tools(request: Request):
    return get_agent_runner(request).tools.list_tools()


@router.post("/runs", status_code=202, response_model=AgentRunRecord)
async def start_agent_run(body: AgentRunRequest, request: Request):
    runner = get_agent_runner(request)
    try:
        return runner.start(body)
    except ValueError as exc:
        raise HTTPException(429, str(exc)) from None


@router.get("/runs", response_model=list[AgentRunRecord])
def list_agent_runs(request: Request):
    return get_agent_runner(request).ledger.list_runs()


@router.get("/runs/{run_id}", response_model=AgentRunRecord)
def get_agent_run(run_id: UUID, request: Request):
    try:
        return get_agent_runner(request).ledger.get_run(run_id.hex)
    except KeyError:
        raise HTTPException(404, "Agent run not found") from None


@router.post("/runs/{run_id}/approve", response_model=AgentRunRecord)
async def approve_agent_run(run_id: UUID, body: AgentApprovalRequest, request: Request):
    runner = get_agent_runner(request)
    try:
        runner.ledger.get_run(run_id.hex)
        return runner.approve(run_id.hex, body.approved)
    except KeyError:
        raise HTTPException(404, "Agent run not found") from None
    except ValueError as exc:
        raise HTTPException(409, str(exc)) from None


@router.post("/runs/{run_id}/cancel", status_code=202, response_model=AgentRunRecord)
async def cancel_agent_run(run_id: UUID, request: Request):
    runner = get_agent_runner(request)
    try:
        runner.ledger.get_run(run_id.hex)
        return runner.cancel(run_id.hex)
    except KeyError:
        raise HTTPException(404, "Agent run not found") from None


@router.post("/runs/{run_id}/retry", status_code=202, response_model=AgentRunRecord)
async def retry_agent_run(run_id: UUID, request: Request):
    runner = get_agent_runner(request)
    try:
        return runner.retry(run_id.hex)
    except KeyError:
        raise HTTPException(404, "Agent run not found") from None
    except ValueError as exc:
        raise HTTPException(409, str(exc)) from None
