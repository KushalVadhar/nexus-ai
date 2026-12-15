"""SQLite-backed usage ledger for token accounting, reservations, and analytics."""

import json
import os
import sqlite3
from contextlib import closing, contextmanager
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Literal
from uuid import uuid4

from .models import (
    BreakdownItem,
    BudgetConfig,
    BudgetStatus,
    BudgetUpdate,
    DailyUsagePoint,
    UsageSummary,
)
from .pricing import estimate_cost_usd


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _env_int(name: str, default: int) -> int:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    try:
        return int(raw)
    except ValueError:
        return default


def _env_float(name: str, default: float) -> float:
    raw = os.getenv(name)
    if raw is None or not raw.strip():
        return default
    try:
        return float(raw)
    except ValueError:
        return default


def default_budget_config() -> BudgetConfig:
    return BudgetConfig(
        daily_token_budget=_env_int("NEXUS_DAILY_TOKEN_BUDGET", 100000),
        warning_threshold_pct=_env_float("NEXUS_BUDGET_WARNING_PCT", 80.0),
        requests_per_minute=_env_int("NEXUS_RPM_LIMIT", 30),
        requests_per_day=_env_int("NEXUS_RPD_LIMIT", 500),
        max_concurrent_requests=_env_int("NEXUS_MAX_CONCURRENT_REQUESTS", 4),
        max_input_chars=_env_int("NEXUS_MAX_INPUT_CHARS", 32000),
        max_output_tokens=_env_int("NEXUS_MAX_OUTPUT_TOKENS", 800),
        duplicate_window_seconds=_env_float("NEXUS_DUPLICATE_WINDOW_SECONDS", 2.0),
    )


class BudgetExceededError(Exception):
    def __init__(self, detail: str):
        super().__init__(detail)
        self.detail = detail


class UsageLedger:
    def __init__(self, path: Path, config: BudgetConfig | None = None):
        self.path = path
        self.config = config or default_budget_config()
        path.parent.mkdir(parents=True, exist_ok=True)
        with self.connection() as db:
            db.executescript("""
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS usage_events (
                    id TEXT PRIMARY KEY,
                    created_at TEXT NOT NULL,
                    day TEXT NOT NULL,
                    source TEXT NOT NULL,
                    conversation_id TEXT,
                    workflow TEXT,
                    provider TEXT NOT NULL,
                    model TEXT NOT NULL,
                    status TEXT NOT NULL,
                    input_tokens INTEGER NOT NULL DEFAULT 0,
                    output_tokens INTEGER NOT NULL DEFAULT 0,
                    total_tokens INTEGER NOT NULL DEFAULT 0,
                    is_estimated INTEGER NOT NULL DEFAULT 1,
                    accounting_source TEXT NOT NULL,
                    original_input_tokens INTEGER,
                    optimized_input_tokens INTEGER,
                    tokens_saved INTEGER NOT NULL DEFAULT 0,
                    latency_ms REAL NOT NULL DEFAULT 0,
                    error_code TEXT,
                    estimated_cost_usd REAL
                );
                CREATE INDEX IF NOT EXISTS idx_usage_events_day ON usage_events(day);
                CREATE INDEX IF NOT EXISTS idx_usage_events_conv ON usage_events(conversation_id);
                CREATE TABLE IF NOT EXISTS usage_reservations (
                    id TEXT PRIMARY KEY,
                    day TEXT NOT NULL,
                    reserved_tokens INTEGER NOT NULL,
                    status TEXT NOT NULL,
                    created_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_usage_res_day_status ON usage_reservations(day, status);
                CREATE TABLE IF NOT EXISTS usage_settings (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
            """)
            cols = {r["name"] for r in db.execute("PRAGMA table_info(usage_events)").fetchall()}
            if "request_id" not in cols:
                db.execute("ALTER TABLE usage_events ADD COLUMN request_id TEXT")
            db.execute(
                "CREATE UNIQUE INDEX IF NOT EXISTS idx_usage_events_req_id "
                "ON usage_events(request_id) WHERE request_id IS NOT NULL"
            )
            # Release any orphaned active reservations from a previous process.
            db.execute("UPDATE usage_reservations SET status='released' WHERE status='active'")
            self._load_persisted_config(db)

    @contextmanager
    def connection(self):
        with closing(sqlite3.connect(self.path, timeout=3)) as db:
            db.row_factory = sqlite3.Row
            db.execute("PRAGMA foreign_keys=ON")
            with db:
                yield db

    def _load_persisted_config(self, db: sqlite3.Connection) -> None:
        row = db.execute("SELECT value FROM usage_settings WHERE key='budget_config'").fetchone()
        if row is None:
            return
        try:
            saved = json.loads(row["value"])
            self.config = self.config.model_copy(update=saved)
        except Exception:
            pass

    def update_config(self, patch: BudgetUpdate) -> BudgetConfig:
        updates = patch.model_dump(exclude_none=True)
        if updates:
            self.config = self.config.model_copy(update=updates)
            with self.connection() as db:
                db.execute(
                    "INSERT INTO usage_settings(key, value) VALUES ('budget_config', ?) "
                    "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                    (self.config.model_dump_json(),),
                )
        return self.config

    @staticmethod
    def _day_bounds(now: datetime | None = None) -> tuple[str, str, int]:
        current = (now or utc_now()).astimezone(timezone.utc)
        day = current.strftime("%Y-%m-%d")
        next_midnight = (current + timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0)
        seconds_left = max(0, int((next_midnight - current).total_seconds()))
        return day, next_midnight.strftime("%Y-%m-%dT%H:%M:%SZ"), seconds_left

    def budget_status(self, now: datetime | None = None) -> BudgetStatus:
        day, next_reset_at, seconds_until_reset = self._day_bounds(now)
        with self.connection() as db:
            consumed, req_count = self._day_totals(db, day)
            reserved = self._day_reserved(db, day)
        remaining = max(0, self.config.daily_token_budget - consumed - reserved)
        pct = min(100.0, round(((consumed + reserved) / self.config.daily_token_budget) * 100.0, 2))
        return BudgetStatus(
            daily_token_budget=self.config.daily_token_budget,
            tokens_consumed_today=consumed,
            tokens_reserved_today=reserved,
            tokens_remaining=remaining,
            percentage_consumed=pct,
            warning_threshold_pct=self.config.warning_threshold_pct,
            warning_triggered=pct >= self.config.warning_threshold_pct,
            budget_exceeded=(consumed + reserved) >= self.config.daily_token_budget,
            requests_today=req_count,
            requests_per_day_limit=self.config.requests_per_day,
            requests_per_minute_limit=self.config.requests_per_minute,
            next_reset_at=next_reset_at,
            seconds_until_reset=seconds_until_reset,
        )

    @staticmethod
    def _day_totals(db: sqlite3.Connection, day: str) -> tuple[int, int]:
        row = db.execute(
            "SELECT COALESCE(SUM(total_tokens), 0) AS tokens, COUNT(*) AS cnt "
            "FROM usage_events WHERE day=? AND status IN ('completed', 'failed', 'cancelled')",
            (day,),
        ).fetchone()
        return int(row["tokens"]), int(row["cnt"])

    @staticmethod
    def _day_reserved(db: sqlite3.Connection, day: str) -> int:
        row = db.execute(
            "SELECT COALESCE(SUM(reserved_tokens), 0) AS reserved "
            "FROM usage_reservations WHERE day=? AND status='active'",
            (day,),
        ).fetchone()
        return int(row["reserved"])

    def reserve_budget(self, estimated_tokens: int, now: datetime | None = None) -> str:
        current = (now or utc_now()).astimezone(timezone.utc)
        day = current.strftime("%Y-%m-%d")
        res_id = uuid4().hex
        with self.connection() as db:
            db.execute("BEGIN IMMEDIATE")
            consumed, req_count = self._day_totals(db, day)
            reserved = self._day_reserved(db, day)
            if req_count >= self.config.requests_per_day:
                raise BudgetExceededError(
                    f"Daily request limit reached ({self.config.requests_per_day} requests/day)."
                )
            if consumed + reserved + max(0, estimated_tokens) > self.config.daily_token_budget:
                raise BudgetExceededError(
                    f"Application daily token budget exceeded ({consumed + reserved}/{self.config.daily_token_budget} tokens used/reserved)."
                )
            db.execute(
                "INSERT INTO usage_reservations(id, day, reserved_tokens, status, created_at) VALUES (?,?,?,?,?)",
                (res_id, day, max(0, estimated_tokens), "active", current.strftime("%Y-%m-%dT%H:%M:%S.%fZ")),
            )
        return res_id

    def reconcile(
        self,
        reservation_id: str | None,
        *,
        source: str,
        provider: str,
        model: str,
        status: str,
        input_tokens: int = 0,
        output_tokens: int = 0,
        total_tokens: int | None = None,
        is_estimated: bool = True,
        accounting_source: str = "estimated",
        conversation_id: str | None = None,
        workflow: str | None = None,
        original_input_tokens: int | None = None,
        optimized_input_tokens: int | None = None,
        tokens_saved: int = 0,
        latency_ms: float = 0.0,
        error_code: str | None = None,
        request_id: str | None = None,
        now: datetime | None = None,
    ) -> str:
        current = (now or utc_now()).astimezone(timezone.utc)
        day = current.strftime("%Y-%m-%d")
        event_id = uuid4().hex
        total = total_tokens if total_tokens is not None else (input_tokens + output_tokens)
        cost_usd = estimate_cost_usd(model, input_tokens, output_tokens) if status == "completed" else None
        with self.connection() as db:
            db.execute("BEGIN IMMEDIATE")
            if reservation_id:
                new_res_status = "reconciled" if status == "completed" else "released"
                db.execute("UPDATE usage_reservations SET status=? WHERE id=?", (new_res_status, reservation_id))
            if request_id:
                existing = db.execute(
                    "SELECT id FROM usage_events WHERE request_id=?", (request_id,)
                ).fetchone()
                if existing is not None:
                    return str(existing["id"])
            db.execute(
                """
                INSERT INTO usage_events (
                    id, created_at, day, source, conversation_id, workflow, provider, model, status,
                    input_tokens, output_tokens, total_tokens, is_estimated, accounting_source,
                    original_input_tokens, optimized_input_tokens, tokens_saved, latency_ms,
                    error_code, estimated_cost_usd, request_id
                ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """,
                (
                    event_id,
                    current.strftime("%Y-%m-%dT%H:%M:%S.%fZ"),
                    day,
                    source,
                    conversation_id,
                    workflow,
                    provider,
                    model,
                    status,
                    max(0, input_tokens),
                    max(0, output_tokens),
                    max(0, total),
                    1 if is_estimated else 0,
                    accounting_source,
                    original_input_tokens,
                    optimized_input_tokens,
                    max(0, tokens_saved),
                    round(max(0.0, latency_ms), 3),
                    error_code,
                    cost_usd,
                    request_id,
                ),
            )
        return event_id

    def release(self, reservation_id: str | None) -> None:
        if not reservation_id:
            return
        with self.connection() as db:
            db.execute("UPDATE usage_reservations SET status='released' WHERE id=? AND status='active'", (reservation_id,))

    def summary(self, range_key: Literal["today", "7d", "30d"] = "7d", now: datetime | None = None) -> UsageSummary:
        current = (now or utc_now()).astimezone(timezone.utc)
        days_back = {"today": 0, "7d": 6, "30d": 29}[range_key]
        start_day = (current - timedelta(days=days_back)).strftime("%Y-%m-%d")
        end_day = current.strftime("%Y-%m-%d")

        with self.connection() as db:
            agg = db.execute(
                """
                SELECT
                    COUNT(*) AS total_requests,
                    COALESCE(SUM(CASE WHEN status='completed' THEN 1 ELSE 0 END), 0) AS successful_requests,
                    COALESCE(SUM(CASE WHEN status!='completed' THEN 1 ELSE 0 END), 0) AS failed_requests,
                    COALESCE(SUM(total_tokens), 0) AS total_tokens,
                    COALESCE(SUM(input_tokens), 0) AS input_tokens,
                    COALESCE(SUM(output_tokens), 0) AS output_tokens,
                    COALESCE(SUM(CASE WHEN accounting_source='provider' THEN total_tokens ELSE 0 END), 0) AS provider_measured_tokens,
                    COALESCE(SUM(CASE WHEN accounting_source='estimated' THEN total_tokens ELSE 0 END), 0) AS estimated_tokens,
                    COALESCE(SUM(CASE WHEN accounting_source='simulated' THEN total_tokens ELSE 0 END), 0) AS simulated_tokens,
                    COALESCE(SUM(tokens_saved), 0) AS total_tokens_saved,
                    COALESCE(AVG(CASE WHEN latency_ms > 0 THEN latency_ms END), 0.0) AS avg_latency_ms,
                    SUM(estimated_cost_usd) AS estimated_cost_usd
                FROM usage_events
                WHERE day >= ? AND day <= ?
                """,
                (start_day, end_day),
            ).fetchone()

            daily_rows = db.execute(
                """
                SELECT
                    day,
                    COUNT(*) AS requests,
                    COALESCE(SUM(CASE WHEN status='completed' THEN 1 ELSE 0 END), 0) AS successful_requests,
                    COALESCE(SUM(CASE WHEN status!='completed' THEN 1 ELSE 0 END), 0) AS failed_requests,
                    COALESCE(SUM(input_tokens), 0) AS input_tokens,
                    COALESCE(SUM(output_tokens), 0) AS output_tokens,
                    COALESCE(SUM(total_tokens), 0) AS total_tokens,
                    COALESCE(SUM(tokens_saved), 0) AS tokens_saved
                FROM usage_events
                WHERE day >= ? AND day <= ?
                GROUP BY day
                ORDER BY day ASC
                """,
                (start_day, end_day),
            ).fetchall()

            wf_rows = db.execute(
                """
                SELECT
                    COALESCE(NULLIF(workflow, ''), source) AS key,
                    COUNT(*) AS requests,
                    COALESCE(SUM(total_tokens), 0) AS total_tokens,
                    COALESCE(SUM(input_tokens), 0) AS input_tokens,
                    COALESCE(SUM(output_tokens), 0) AS output_tokens,
                    COALESCE(SUM(tokens_saved), 0) AS tokens_saved
                FROM usage_events
                WHERE day >= ? AND day <= ?
                GROUP BY key
                ORDER BY total_tokens DESC, requests DESC
                """,
                (start_day, end_day),
            ).fetchall()

            prov_rows = db.execute(
                """
                SELECT
                    provider || ' · ' || model AS key,
                    COUNT(*) AS requests,
                    COALESCE(SUM(total_tokens), 0) AS total_tokens,
                    COALESCE(SUM(input_tokens), 0) AS input_tokens,
                    COALESCE(SUM(output_tokens), 0) AS output_tokens,
                    COALESCE(SUM(tokens_saved), 0) AS tokens_saved
                FROM usage_events
                WHERE day >= ? AND day <= ?
                GROUP BY provider, model
                ORDER BY total_tokens DESC, requests DESC
                """,
                (start_day, end_day),
            ).fetchall()

        return UsageSummary(
            range=range_key,
            total_requests=int(agg["total_requests"]),
            successful_requests=int(agg["successful_requests"]),
            failed_requests=int(agg["failed_requests"]),
            total_tokens=int(agg["total_tokens"]),
            input_tokens=int(agg["input_tokens"]),
            output_tokens=int(agg["output_tokens"]),
            provider_measured_tokens=int(agg["provider_measured_tokens"]),
            estimated_tokens=int(agg["estimated_tokens"]),
            simulated_tokens=int(agg["simulated_tokens"]),
            total_tokens_saved=int(agg["total_tokens_saved"]),
            avg_latency_ms=round(float(agg["avg_latency_ms"]), 2),
            estimated_cost_usd=round(float(agg["estimated_cost_usd"]), 6)
            if agg["estimated_cost_usd"] is not None
            else None,
            budget=self.budget_status(now=current),
            daily_series=[DailyUsagePoint(**dict(r)) for r in daily_rows],
            by_workflow=[BreakdownItem(**dict(r)) for r in wf_rows],
            by_provider=[BreakdownItem(**dict(r)) for r in prov_rows],
        )

    def events(self, limit: int = 50, conversation_id: str | None = None) -> list[dict]:
        with self.connection() as db:
            if conversation_id:
                rows = db.execute(
                    "SELECT * FROM usage_events WHERE conversation_id=? ORDER BY created_at DESC LIMIT ?",
                    (conversation_id, limit),
                ).fetchall()
            else:
                rows = db.execute(
                    "SELECT * FROM usage_events ORDER BY created_at DESC LIMIT ?",
                    (limit,),
                ).fetchall()
        return [dict(r) for r in rows]

    def conversation_totals(self, conversation_id: str) -> dict:
        with self.connection() as db:
            row = db.execute(
                """
                SELECT
                    COUNT(*) AS requests,
                    COALESCE(SUM(input_tokens), 0) AS input_tokens,
                    COALESCE(SUM(output_tokens), 0) AS output_tokens,
                    COALESCE(SUM(total_tokens), 0) AS total_tokens,
                    COALESCE(SUM(tokens_saved), 0) AS tokens_saved
                FROM usage_events WHERE conversation_id=?
                """,
                (conversation_id,),
            ).fetchone()
        return dict(row)
