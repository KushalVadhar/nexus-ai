# Studio implementation order

1. **Foundation.** Validate and version graph documents, persist run snapshots and ordered node events, and exercise a deterministic mock through FastAPI. Keep chat endpoints compatible.
2. **Visual studio.** Run the foundation through Flutter, inspect node inputs and outputs, then extend graph authoring with connections, layout, undo and import/export.
3. **Provider execution.** Introduce live workflow calls after reservations, cancellation accounting, and measured usage are tested. Keep chat’s existing Gemini support independent.
4. **Debugger.** Begin with read-only recorded events. Add compatible checkpoint continuation and branching with explicit side-effect handling.
5. **Optimization.** Compare configurable context strategies using identical inputs, distinguish estimates from provider measurements, and report discarded context.
6. **Evaluation.** Reuse immutable versions and traces for paired runs, deterministic checks, failure simulation, and benchmarks.
7. **Release.** Exercise desktop and mobile flows, add CI and packaging, review storage and network policy, and verify deployment instructions.

## Repository audit

Phase 1 is implemented. The first Phase 2 slice supports canvas selection, pan and zoom, insertion after a node, template editing, undo/redo, saved versions, simulation, and inspecting recorded steps. The Phase 2 delivery below extends this initial slice. Recorded replay is available ahead of checkpoint branching.

Verification on December 5, 2026 passed 11 backend tests, six Flutter tests, Flutter analysis and the release web build. Local Chrome completed the example with 20 events, reopened it from history and displayed the selected node's trace at desktop and 390 px widths. Native device verification of the new Studio remains open.

Flutter already separates UI, conversation state, models and HTTP/storage. Keep the device-local conversation schema and stop/retry behavior. FastAPI already validates chat context and deadlines, isolates keys and supports labeled mock, Gemini and OpenAI providers. Chat streams NDJSON. Historical token usage cannot be reconstructed from saved text. Studio execution events need a separate storage lifecycle from chat history.

The repository folder has Android, iOS and web runners, three existing README files, screenshots and tests. No Git metadata or initial AGENTS.md was present. The Java modernization hooks are separate from the application. Local HTTP and an unauthenticated API suit the loopback demo. Before remote hosting, add identity, isolation, rate limits, and storage retention. The initial studio needs neither a new Dart state library nor an orchestration service.

## Phase 2 delivery

The editor now supports direct port wiring, B?zier hit testing, dragging, group selection, local undo, JSON interchange, workflow archival and stored positions. The mock engine supports conditional routing and JSON formatting. Autosave is opt-in and debounced. Invalid drafts stay in memory until repaired. New workflow metadata records UTC creation and modification times. Earlier revisions retain unknown timestamps where the old ledger recorded none.

Remaining work includes durable human approval, recovery of invalid drafts after browser shutdown, hardware GPU profiling and native device verification. Phase 3 can build on immutable versions, port validation and ordered events. Live token reservations and provider reconciliation still require separate implementation.

## Phase 3 delivery (Token management, optimization, live Studio LLM & analytics)

- **Completed**:
  - Application-enforced daily token budget with atomic reservation/reconciliation, UTC midnight reset countdown, and warning thresholds (`apps/api/usage/`).
  - Request guard enforcing RPM, RPD, concurrency caps, and duplicate request prevention while preserving instant retry on failure.
  - Modular `TokenOptimizer` (`apps/api/optimizer/engine.py`) with whitespace normalization, history deduplication, workflow prompt compression, token-aware trimming, and extractive history summarization, wired to Flutter chat requests.
  - Optional configured pricing calculation (`NEXUS_MODEL_PRICING_JSON`) without fabricating provider rates.
  - Live `llm` node in Workflow Studio (`apps/api/studio/graph.py`, `engine.py`, `apps/client/lib/studio/editor_graph.dart`) wired to provider usage accounting.
  - Controlled Agentic AI foundation (`apps/api/agent/` and `apps/client/lib/ui/agent_screen.dart`): bounded Plan -> Safe Tools -> Solution -> Self-Review workflow with explicit tool allowlisting, max steps/tokens/timeout, human approval gate, and SQLite audit history.
  - Responsive Flutter Usage & Token Analytics dashboard (`apps/client/lib/ui/usage_analytics_view.dart`) with `Today` / `7 days` / `30 days` views and budget configuration.
  - Chat UX upgrades: conversation search, fenced code block rendering with Copy Code, Copy Message, Regenerate, and Edit & Resend.
  - Containerization & CI: `apps/api/Dockerfile`, `docker-compose.yml`, `.github/workflows/ci.yml`.
- **CodeAtlas MVP (Feature-Flagged)**:
  - Implemented isolated, deterministic-first static analyzer (`apps/api/codeatlas/` & `apps/client/lib/ui/codeatlas_screen.dart`), gated by `NEXUS_ENABLE_CODEATLAS`. Supports Python, Dart, JavaScript, and TypeScript with path-traversal protection, secret/env exclusion, verified static dependency extraction, and consent-gated AI Q&A.
- **Release Candidate 1 (`v1.0.0-rc1`)**:
  - Added `fast` / `balanced` / `deep` context optimization modes, reproducible 7-scenario optimizer benchmarks (`apps/api/benchmark_optimizer.py` & `BENCHMARKS.md`), multi-workflow Agentic AI (`software_dev`, `interview_prep`, `research_analysis`) with retry, centralized `SettingsScreen`, `GET /ready`, `X-Request-ID` structured logging, `CHANGELOG.md`, `DEPLOYMENT.md`, and `DEMO.md`.
- **Planned / Deferred**:
  - Cross-version checkpoint migration and durable pause/resume.
  - Batch evaluations across datasets and multiple workflows.
  - Multi-user authentication, per-user isolation, and TLS for public cloud hosting.
  - CodeAtlas repository analysis module (evaluated as a separate future module so it does not delay core platform stability).

### Phase 2 verification and file inventory

The baseline passed six Flutter and twelve backend tests. The Phase 2 suite passed twelve Flutter and thirteen backend tests, including legacy chat, drag undo, phone-width port wiring, cycle rejection, serialized positions, inactive branch joins, workflow archival and event-stream reconnection. Dart formatting, Flutter analysis and the release web build passed. Chrome exercised the edited code review workflow at 1440 ? 960 and the inspector at 390 ? 844. The recorded example completed with 20 real ledger events.

| Area | Files |
|---|---|
| New editor model and tests | `apps/client/lib/studio/editor_graph.dart`, `apps/client/test/editor_test.dart` |
| Flutter workspace | `apps/client/lib/studio/graph_canvas.dart`, `studio_screen.dart`, `studio_controller.dart`, `studio_api.dart` under the same directory, `apps/client/lib/app/nexus_app.dart`, `apps/client/test/studio_controller_test.dart` |
| Backend and regressions | `apps/api/studio/graph.py`, `engine.py`, `storage.py`, `routes.py` under the same directory, `apps/api/test_studio.py` |
| Documentation and evidence | README, ARCHITECTURE, DEVELOPMENT, SECURITY, LEARNING, INTERVIEW, PRODUCT, ROADMAP and BENCHMARKS Markdown files, plus `docs/screenshots/workflow-studio.png` |

## December 15 checkpoint and evaluation update

Studio supports same-version continuation, replacement outputs, deterministic downstream failure injection and per-node comparisons of two terminal runs. Reused provider outputs can serve as checkpoints. A new live provider call requires a separate explicit workflow run. Cross-version continuation, durable pause/resume and batch evaluation suites remain open.
