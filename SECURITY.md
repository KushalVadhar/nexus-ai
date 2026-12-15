# Local data and trust boundaries

Bind FastAPI to loopback and use one worker. The local Studio endpoints have no user accounts. Anyone with access to the service can read the stored inputs and outputs, modify workflows, or delete completed traces. CORS limits browser origins and does not authenticate requests.

Simulation accepts a bounded graph with allowlisted operations. It treats snippets and prompt templates as text. The engine has no shell, file access node, arbitrary HTTP node or provider call. Graphs are capped at 128 nodes and 256 edges, individual inputs and outputs at 8,000 characters, and run deadlines at 30 seconds.

Use synthetic snippets for demonstrations. The local SQLite database stores traces in plaintext. A filter rejects configured provider keys and common credential patterns before storage, but cannot recognize every secret. History deletion removes the execution and associated events from database queries. Workflow revisions remain available. There is no automatic retention period or secure disk erasure.

Keep provider credentials in the backend environment. If a key has been shared in a chat, rotate it with the provider and replace the server copy. Before shared deployment, add authentication, ownership checks, quotas, retention and TLS.

## Application-enforced rate limits and budgets

`RequestGuard` (`apps/api/usage/limiter.py`) enforces per-minute request limits, maximum concurrent requests, and short-window duplicate submission prevention. `UsageLedger` (`apps/api/usage/storage.py`) enforces application-level daily token and request budgets via atomic SQLite reservations (`BEGIN IMMEDIATE`). These limits are application-defined controls and are distinct from upstream AI provider account quotas. Usage events store token counts, timestamps, workflow names, and latency without storing raw chat message bodies.

## CodeAtlas static analysis boundaries

`CodeAtlas` (`apps/api/codeatlas/analyzer.py`) performs pure static parsing (Python `ast` and regex for Dart/JS/TS) and never executes imported code. Path traversal (`..`), absolute paths, `.env` files, key/DB binaries, and credential patterns are rejected before analysis. Sending compact static context to an external AI provider via `/codeatlas/ask` is blocked unless `consent_to_send_to_provider=true` is explicitly set.

## Controlled agentic execution

`AgentRunner` (`apps/api/agent/runner.py`) only executes deterministic, read-only tools from `ToolRegistry` (`analyze_code_metrics`, `extract_symbols`, `validate_json_payload`, `build_review_checklist`) with strict input-size validation (`<= 8,000` chars). Shell execution, filesystem writes, and arbitrary network calls are disallowed. Runs enforce `max_steps` (`<= 8`), `max_tokens` (`<= 16,000`), `timeout_seconds` (`<= 30`), cancellation, and an optional human-approval gate (`require_approval=true`).

Workflow export copies only the graph document after server validation. Provider settings from the server environment and execution payloads are excluded. Prompt and label text are user-authored and require review before sharing. Removing a workflow archives its library entry so old run references still resolve. Clipboard contents are managed by the operating system.
