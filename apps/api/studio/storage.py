"""Local SQLite ledger. A write transaction owns each state transition."""
import json
import sqlite3
from contextlib import closing, contextmanager
from pathlib import Path
from uuid import uuid4


class Ledger:
    def __init__(self, path: Path):
        self.path = path
        path.parent.mkdir(parents=True, exist_ok=True)
        with self.connection() as db:
            db.executescript("""
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS workflows (
                    id TEXT, version INTEGER, graph TEXT NOT NULL,
                    PRIMARY KEY (id,version));
                CREATE TABLE IF NOT EXISTS workflow_meta (
                    id TEXT PRIMARY KEY, created TEXT, modified TEXT, archived INTEGER DEFAULT 0);
                INSERT OR IGNORE INTO workflow_meta(id) SELECT DISTINCT id FROM workflows;
                CREATE TABLE IF NOT EXISTS runs (
                    id TEXT PRIMARY KEY, workflow_id TEXT NOT NULL, version INTEGER NOT NULL,
                    status TEXT NOT NULL, created TEXT NOT NULL DEFAULT
                    (strftime('%Y-%m-%dT%H:%M:%fZ','now')),
                    FOREIGN KEY(workflow_id,version) REFERENCES workflows(id,version));
                CREATE TABLE IF NOT EXISTS events (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT,
                    run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
                    node TEXT, status TEXT NOT NULL, data TEXT NOT NULL,
                    at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ','now')));
                CREATE INDEX IF NOT EXISTS events_run_seq ON events(run_id,seq);
            """)
            # Local deployment runs one worker. Never resume an interrupted operation.
            for row in db.execute("""
                SELECT r.id,w.graph FROM runs r JOIN workflows w
                ON w.id=r.workflow_id AND w.version=r.version WHERE r.status='running'
            """).fetchall():
                states = {node["id"]: "pending" for node in json.loads(row["graph"])["nodes"]}
                for event in db.execute("SELECT node,status FROM events WHERE run_id=? AND node IS NOT NULL ORDER BY seq", (row["id"],)):
                    states[event["node"]] = event["status"]
                for node, state in states.items():
                    if state in {"pending", "running"}:
                        terminal = "failed" if state == "running" else "skipped"
                        self._event(db, row["id"], node, terminal, {"reason": "Server restarted"})
                self._event(db, row["id"], None, "failed", {"reason": "Server restarted"})

    @contextmanager
    def connection(self):
        with closing(sqlite3.connect(self.path, timeout=3)) as db:
            db.row_factory = sqlite3.Row
            db.execute("PRAGMA foreign_keys=ON")
            with db:
                yield db

    def save(self, graph, workflow_id=None, base=None):
        with self.connection() as db:
            db.execute("BEGIN IMMEDIATE")
            key = workflow_id or uuid4().hex
            latest = db.execute("SELECT MAX(version) FROM workflows WHERE id=?", (key,)).fetchone()[0]
            if latest and db.execute("SELECT archived FROM workflow_meta WHERE id=?", (key,)).fetchone()[0]:
                raise KeyError(key)
            if workflow_id and latest is None:
                raise KeyError(key)
            if latest != base:
                raise ValueError("Version changed; reload before saving")
            now = db.execute("SELECT strftime('%Y-%m-%dT%H:%M:%fZ','now')").fetchone()[0]
            db.execute("INSERT INTO workflow_meta(id,created,modified) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET modified=excluded.modified", (key,now,now))
            version = (latest or 0) + 1
            db.execute("INSERT INTO workflows VALUES (?,?,?)", (key, version, graph.model_dump_json()))
        return {"id": key, "version": version}

    def workflows(self):
        with self.connection() as db:
            return [dict(row) for row in db.execute("""
                SELECT w.id,w.version,json_extract(w.graph,'$.name') AS name,m.created,m.modified FROM workflows w JOIN workflow_meta m ON w.id=m.id
                WHERE m.archived=0 AND version=(SELECT MAX(version) FROM workflows WHERE id=w.id)
                ORDER BY w.rowid DESC LIMIT 100""")]

    def archive(self, key):
        with self.connection() as db:
            if not db.execute("UPDATE workflow_meta SET archived=1 WHERE id=? AND archived=0", (key,)).rowcount:
                raise KeyError(key)

    def graph(self, key, version):
        with self.connection() as db:
            row = db.execute("SELECT graph FROM workflows WHERE id=? AND version=?", (key, version)).fetchone()
        if row is None:
            raise KeyError(key)
        return json.loads(row[0])

    def start(self, key, version, metadata=None):
        run_id = uuid4().hex
        with self.connection() as db:
            db.execute("INSERT INTO runs(id,workflow_id,version,status) VALUES (?,?,?,'running')",
                       (run_id,key,version))
            self._event(db, run_id, None, "running", metadata or {"mode": "simulation"})
        return run_id

    @staticmethod
    def _event(db, run_id, node, status, data):
        db.execute("INSERT INTO events(run_id,node,status,data) VALUES (?,?,?,?)",
                   (run_id,node,status,json.dumps(data)))
        if node is None:
            db.execute("UPDATE runs SET status=? WHERE id=?", (status,run_id))

    def event(self, run_id, node, status, data):
        with self.connection() as db:
            self._event(db, run_id,node,status,data)

    def runs(self):
        with self.connection() as db:
            return [dict(r) for r in db.execute("SELECT * FROM runs ORDER BY rowid DESC LIMIT 100")]

    def run(self, key):
        with self.connection() as db:
            row = db.execute("SELECT * FROM runs WHERE id=?", (key,)).fetchone()
        if row is None:
            raise KeyError(key)
        return dict(row)

    def events(self, key, after=0):
        with self.connection() as db:
            rows = db.execute("SELECT * FROM events WHERE run_id=? AND seq>? ORDER BY seq", (key,after))
            return [{**dict(r), "data": json.loads(r["data"])} for r in rows]

    def delete(self, key):
        with self.connection() as db:
            if not db.execute("DELETE FROM runs WHERE id=? AND status!='running'", (key,)).rowcount:
                raise ValueError("Run must exist and be terminal")
