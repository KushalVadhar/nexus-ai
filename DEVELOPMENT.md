# Working on Nexus

Start FastAPI and Flutter using the two terminal commands in [README](README.md). The interactive API contract is available at `http://localhost:8000/docs`. An empty Studio database opens the example graph. Running a draft saves a version automatically.

From the repository root, run the backend and client checks in PowerShell:

```powershell
Push-Location apps/api
..\..\.venv\Scripts\python.exe -m unittest -v
..\..\.venv\Scripts\python.exe benchmark_studio.py
Pop-Location
Push-Location apps/client
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build web --no-web-resources-cdn
Pop-Location
```

> Note: If your Windows environment sets `HTTP_PROXY` / `HTTPS_PROXY` without `NO_PROXY`, set `$env:NO_PROXY="127.0.0.1,localhost"` before running `flutter test` so Dart's local test WebSocket connects directly.

## Architecture Map

- **Chat & Provider Abstraction**: `apps/api/main.py`, `apps/api/providers.py`
- **Token Management & Budgets**: `apps/api/usage/` (`models.py`, `estimator.py`, `limiter.py`, `storage.py`, `routes.py`)
- **Modular Token Optimization Engine**: `apps/api/optimizer/engine.py`
- **Workflow Studio Backend**: `apps/api/studio/` (`graph.py`, `engine.py`, `storage.py`, `routes.py`)
- **Flutter Client**: `apps/client/lib/` (`state/workspace.dart`, `data/usage_api.dart`, `ui/usage_analytics_view.dart`, `ui/history_panel.dart`, `ui/chat/message_list.dart`, `studio/*`)

## Current Checkpoint (v1.0.0)

- **Current phase**: `v1.0.0` complete for local/self-hosted single-tenant deployment (mock-ready and Gemini/OpenAI-configurable).
- **Implemented in final v1.0.0 pass**:
  - `request_id` idempotency in `UsageLedger.reconcile` (`apps/api/usage/storage.py`) preventing duplicate usage rows.
  - Data management controls in `SettingsScreen` (`apps/client/lib/ui/settings_screen.dart`): Export conversations JSON, Export usage history JSON, Reset preferences, and Clear local conversations.
  - Hardened `.github/workflows/ci.yml` with pip/Flutter caching, `compileall`, and Docker build validation.
  - End-to-end journey test (`apps/api/test_e2e_journey.py`) verifying full lifecycle and simulated backend restart persistence.
  - Release & portfolio docs: `ACCEPTANCE_TESTS.md`, `CASE_STUDY.md`, `PORTFOLIO.md`, `CHANGELOG.md` (`v1.0.0`).
- **Next development step**: Run live Gemini/OpenAI smoke tests with real API keys, verify `docker compose up --build` on a Docker host, and proceed to Phase 4 (Studio checkpoint branching) or multi-user auth/PostgreSQL if hosting publicly.

- **Current phase**: Release Candidate 1 (`v1.0.0-rc1`) — Core AI infrastructure, optimization, analytics, chat UX, controlled multi-workflow agent, settings, observability, and CodeAtlas MVP complete.
- **Implemented in this milestone**:
  - `fast` / `balanced` / `deep` context optimization modes (`apps/api/optimizer/engine.py`) controlling real context-window and max-output token limits, wired end-to-end from Flutter `SettingsController` & `Workspace`.
  - Reproducible 7-scenario optimizer benchmark suite (`apps/api/benchmark_optimizer.py`) with measured results recorded in `BENCHMARKS.md`.
  - Multi-workflow Agentic AI (`software_dev`, `interview_prep`, `research_analysis`) with `POST /agent/runs/{id}/retry` and updated `AgentScreen` (`apps/client/lib/ui/agent_screen.dart`).
  - Feature-flagged CodeAtlas MVP (`apps/api/codeatlas/` & `apps/client/lib/ui/codeatlas_screen.dart`) with static Python/Dart/JS/TS analysis, path-traversal/secret protection, and explicit consent-gated AI Q&A.
  - Centralized `SettingsScreen` (`apps/client/lib/ui/settings_screen.dart`) with theme, optimization mode, and local history clearing.
  - `X-Request-ID` tracing in structured logs and `GET /ready` SQLite readiness endpoint (`apps/api/main.py`).
  - Release docs: `CHANGELOG.md`, `DEPLOYMENT.md`, `DEMO.md`.
- **Current limitations**: Local loopback single-tenant deployment without user authentication; `estimated_cost_usd` is `null` unless `NEXUS_MODEL_PRICING_JSON` is configured; Studio `approval` node remains preview-only; native Android/iOS physical device verification of the latest UI changes remains open.
- **Next development step**: Run live provider smoke checks with real keys when ready, then proceed to Phase 4 (Studio checkpoint branching) or multi-user authentication + PostgreSQL for public cloud hosting.
