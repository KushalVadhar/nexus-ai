"""FastAPI router for token usage analytics and application budget controls."""

from typing import Annotated, Literal

from fastapi import APIRouter, Query, Request

from .models import BudgetStatus, BudgetUpdate, UsageSummary

router = APIRouter(prefix="/usage", tags=["Usage & Budgets"])


def get_usage_ledger(request: Request):
    ledger = getattr(request.app.state, "usage_ledger", None)
    if ledger is None:
        from pathlib import Path
        import os
        from .storage import UsageLedger

        path = Path(os.getenv("NEXUS_USAGE_DB", Path(__file__).resolve().parent.parent / ".local" / "usage.sqlite3"))
        ledger = UsageLedger(path)
        request.app.state.usage_ledger = ledger
    return ledger


def get_request_guard(request: Request):
    guard = getattr(request.app.state, "request_guard", None)
    if guard is None:
        from .limiter import RequestGuard

        ledger = get_usage_ledger(request)
        guard = RequestGuard(
            rpm=ledger.config.requests_per_minute,
            max_concurrent=ledger.config.max_concurrent_requests,
            duplicate_window_seconds=ledger.config.duplicate_window_seconds,
        )
        request.app.state.request_guard = guard
    return guard


@router.get("/budget", response_model=BudgetStatus)
def get_budget(request: Request):
    return get_usage_ledger(request).budget_status()


@router.put("/budget", response_model=BudgetStatus)
def update_budget(body: BudgetUpdate, request: Request):
    ledger = get_usage_ledger(request)
    cfg = ledger.update_config(body)
    get_request_guard(request).configure(
        rpm=cfg.requests_per_minute,
        max_concurrent=cfg.max_concurrent_requests,
        duplicate_window_seconds=cfg.duplicate_window_seconds,
    )
    return ledger.budget_status()


@router.get("/summary", response_model=UsageSummary)
def get_summary(
    request: Request,
    range: Annotated[Literal["today", "7d", "30d"], Query()] = "7d",
):
    return get_usage_ledger(request).summary(range)


@router.get("/events")
def get_events(
    request: Request,
    limit: Annotated[int, Query(ge=1, le=200)] = 50,
    conversation_id: str | None = None,
):
    return get_usage_ledger(request).events(limit=limit, conversation_id=conversation_id)


@router.get("/conversations/{conversation_id}")
def get_conversation_usage(conversation_id: str, request: Request):
    return get_usage_ledger(request).conversation_totals(conversation_id)
