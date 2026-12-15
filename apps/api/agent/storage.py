"""SQLite persistence for bounded agent runs and step audit logs."""

import sqlite3
from contextlib import closing, contextmanager
from datetime import datetime, timezone
from pathlib import Path
from uuid import uuid4

from .models import AgentRunRecord, AgentStepRecord


def _utc_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


class AgentLedger:
    def __init__(self, path: Path):
        self.path = path
        path.parent.mkdir(parents=True, exist_ok=True)
        with self.connection() as db:
            db.executescript("""
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS agent_runs (
                    id TEXT PRIMARY KEY,
                    goal TEXT NOT NULL,
                    workflow TEXT NOT NULL DEFAULT 'software_dev',
                    code_context TEXT NOT NULL DEFAULT '',
                    status TEXT NOT NULL,
                    max_steps INTEGER NOT NULL,
                    max_tokens INTEGER NOT NULL,
                    tokens_used INTEGER NOT NULL DEFAULT 0,
                    require_approval INTEGER NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    final_output TEXT,
                    error TEXT
                );
                CREATE TABLE IF NOT EXISTS agent_steps (
                    run_id TEXT NOT NULL REFERENCES agent_runs(id) ON DELETE CASCADE,
                    step_index INTEGER NOT NULL,
                    stage TEXT NOT NULL,
                    title TEXT NOT NULL,
                    status TEXT NOT NULL,
                    tool_name TEXT,
                    input_summary TEXT NOT NULL DEFAULT '',
                    output_summary TEXT NOT NULL DEFAULT '',
                    tokens_used INTEGER NOT NULL DEFAULT 0,
                    duration_ms REAL NOT NULL DEFAULT 0,
                    PRIMARY KEY (run_id, step_index)
                );
            """)
            cols = {r["name"] for r in db.execute("PRAGMA table_info(agent_runs)").fetchall()}
            if "workflow" not in cols:
                db.execute("ALTER TABLE agent_runs ADD COLUMN workflow TEXT NOT NULL DEFAULT 'software_dev'")
            if "code_context" not in cols:
                db.execute("ALTER TABLE agent_runs ADD COLUMN code_context TEXT NOT NULL DEFAULT ''")
            now = _utc_iso()
            db.execute(
                "UPDATE agent_runs SET status='failed', error='Server restarted', updated_at=? "
                "WHERE status IN ('running', 'awaiting_approval')",
                (now,),
            )

    @contextmanager
    def connection(self):
        with closing(sqlite3.connect(self.path, timeout=3)) as db:
            db.row_factory = sqlite3.Row
            db.execute("PRAGMA foreign_keys=ON")
            with db:
                yield db

    def create_run(
        self,
        goal: str,
        max_steps: int,
        max_tokens: int,
        require_approval: bool,
        *,
        workflow: str = "software_dev",
        code_context: str = "",
    ) -> str:
        run_id = uuid4().hex
        now = _utc_iso()
        with self.connection() as db:
            db.execute(
                """
                INSERT INTO agent_runs(
                    id, goal, workflow, code_context, status, max_steps, max_tokens,
                    require_approval, created_at, updated_at
                ) VALUES (?,?,?,?,?,?,?,?,?,?)
                """,
                (
                    run_id,
                    goal,
                    workflow,
                    code_context,
                    "running",
                    max_steps,
                    max_tokens,
                    1 if require_approval else 0,
                    now,
                    now,
                ),
            )
        return run_id

    def upsert_step(self, run_id: str, step: AgentStepRecord) -> None:
        with self.connection() as db:
            db.execute(
                """
                INSERT INTO agent_steps(
                    run_id, step_index, stage, title, status, tool_name,
                    input_summary, output_summary, tokens_used, duration_ms
                ) VALUES (?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(run_id, step_index) DO UPDATE SET
                    status=excluded.status,
                    input_summary=excluded.input_summary,
                    output_summary=excluded.output_summary,
                    tokens_used=excluded.tokens_used,
                    duration_ms=excluded.duration_ms
                """,
                (
                    run_id,
                    step.step_index,
                    step.stage,
                    step.title,
                    step.status,
                    step.tool_name,
                    step.input_summary[:1000],
                    step.output_summary[:4000],
                    step.tokens_used,
                    step.duration_ms,
                ),
            )

    def update_run(
        self,
        run_id: str,
        *,
        status: str | None = None,
        tokens_used: int | None = None,
        final_output: str | None = None,
        error: str | None = None,
    ) -> None:
        now = _utc_iso()
        with self.connection() as db:
            row = db.execute("SELECT * FROM agent_runs WHERE id=?", (run_id,)).fetchone()
            if row is None:
                raise KeyError(run_id)
            db.execute(
                """
                UPDATE agent_runs
                SET status=?, tokens_used=?, final_output=?, error=?, updated_at=?
                WHERE id=?
                """,
                (
                    status if status is not None else row["status"],
                    tokens_used if tokens_used is not None else row["tokens_used"],
                    final_output if final_output is not None else row["final_output"],
                    error if error is not None else row["error"],
                    now,
                    run_id,
                ),
            )

    def get_run(self, run_id: str) -> AgentRunRecord:
        with self.connection() as db:
            row = db.execute("SELECT * FROM agent_runs WHERE id=?", (run_id,)).fetchone()
            if row is None:
                raise KeyError(run_id)
            step_rows = db.execute(
                "SELECT * FROM agent_steps WHERE run_id=? ORDER BY step_index ASC", (run_id,)
            ).fetchall()
        steps = [
            AgentStepRecord(
                step_index=s["step_index"],
                stage=s["stage"],
                title=s["title"],
                status=s["status"],
                tool_name=s["tool_name"],
                input_summary=s["input_summary"],
                output_summary=s["output_summary"],
                tokens_used=s["tokens_used"],
                duration_ms=s["duration_ms"],
            )
            for s in step_rows
        ]
        return AgentRunRecord(
            id=row["id"],
            goal=row["goal"],
            workflow=row["workflow"] if "workflow" in row.keys() else "software_dev",
            status=row["status"],
            max_steps=row["max_steps"],
            max_tokens=row["max_tokens"],
            tokens_used=row["tokens_used"],
            require_approval=bool(row["require_approval"]),
            created_at=row["created_at"],
            updated_at=row["updated_at"],
            final_output=row["final_output"],
            error=row["error"],
            steps=steps,
        )

    def get_run_context(self, run_id: str) -> str:
        with self.connection() as db:
            row = db.execute("SELECT code_context FROM agent_runs WHERE id=?", (run_id,)).fetchone()
        if row is None:
            raise KeyError(run_id)
        return row["code_context"] or ""

    def list_runs(self, limit: int = 25) -> list[AgentRunRecord]:
        with self.connection() as db:
            rows = db.execute(
                "SELECT id FROM agent_runs ORDER BY created_at DESC LIMIT ?", (limit,)
            ).fetchall()
        return [self.get_run(r["id"]) for r in rows]
