# Changelog

## v1.0.0 — Production Release (2026-12-10)

### Added
- **Token Management & Budgets (`apps/api/usage/`)**: SQLite-backed `UsageLedger` with atomic `BEGIN IMMEDIATE` reservations, post-call reconciliation, UTC midnight reset countdown, warning thresholds, opt-in `NEXUS_MODEL_PRICING_JSON` cost estimation, and `/usage/*` endpoints.
- **Request Guard (`apps/api/usage/limiter.py`)**: Enforces RPM, RPD, concurrency caps, and short-window duplicate submission prevention while allowing immediate retries on failure.
- **Context Optimization Engine (`apps/api/optimizer/`)**: Standalone `TokenOptimizer` with `fast`, `balanced`, and `deep` modes, whitespace normalization, workflow prompt tightening, history deduplication, token-aware context trimming, extractive history summarization, and safe fallback.
- **Reproducible Benchmarks (`apps/api/benchmark_optimizer.py`)**: 7-scenario deterministic benchmark suite recorded in `BENCHMARKS.md`.
- **Usage Analytics Dashboard (`apps/client/lib/ui/usage_analytics_view.dart`)**: Responsive `Today` / `7 days` / `30 days` dashboard with budget configuration and accounting-source breakdown (`Provider-measured`, `Estimated`, `Simulated`).
- **Controlled Agentic AI (`apps/api/agent/` & `apps/client/lib/ui/agent_screen.dart`)**: Multi-workflow (`software_dev`, `interview_prep`, `research_analysis`) bounded execution with allowlisted read-only tools, `max_steps`, `max_tokens`, `timeout_seconds`, human approval gate, cancellation, and retry.
- **CodeAtlas MVP (`apps/api/codeatlas/` & `apps/client/lib/ui/codeatlas_screen.dart`)**: Feature-flagged deterministic static analyzer for Python, Dart, JavaScript, and TypeScript with path-traversal protection and consent-gated AI Q&A.
- **Centralized Settings & Observability**: `SettingsScreen` (theme, optimization mode, local history clear), `GET /ready`, `X-Request-ID` response headers, and pure-ASGI structured request logging.
- **Chat UX**: Conversation search, fenced code blocks with Copy Code, Copy Message, Regenerate, and Edit & Resend.
- **Deployment & CI**: `apps/api/Dockerfile`, `docker-compose.yml`, `.github/workflows/ci.yml`.
