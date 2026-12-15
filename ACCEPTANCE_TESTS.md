# Nexus AI v1.0 Acceptance Test Checklist

| Area | Criterion | Status | Evidence |
|---|---|---|---|
| Core Chat | Streaming NDJSON chat, stop generation, retry without duplicates | Passed | `apps/api/test_api.py`, `apps/client/test/widget_test.dart` |
| Chat UX | Copy message, fenced code blocks + copy code, regenerate, edit & resend, search | Passed | `apps/client/test/usage_and_chat_test.dart` |
| Persistence | Local conversation history, settings, usage events, studio runs survive restart | Passed | `apps/api/test_e2e_journey.py`, `apps/client/test/widget_test.dart` |
| Mock Provider | Credential-free deterministic mock mode for chat, Studio, Agent, CodeAtlas | Passed | `apps/api/test_api.py`, `apps/api/test_e2e_journey.py` |
| Gemini Integration | Request format, streaming chunks, error mapping, timeout, usage extraction (mock transport) | Passed | `apps/api/test_api.py`; live paid key smoke check unverified in this session |
| Token Accounting | Input/output/total tokens, `provider`/`estimated`/`simulated` labels, `request_id` idempotency | Passed | `apps/api/test_usage_and_optimizer.py`, `apps/api/test_e2e_journey.py` |
| Daily Budgets | Atomic `BEGIN IMMEDIATE` reservation, reconciliation, UTC reset, HTTP 429 enforcement | Passed | `apps/api/test_usage_and_optimizer.py`, `apps/api/test_e2e_journey.py` |
| Token Optimization | `fast` / `balanced` / `deep` modes, extractive summary, 7-scenario benchmarks | Passed | `apps/api/benchmark_optimizer.py`, `BENCHMARKS.md` |
| Analytics Dashboard | `Today` / `7d` / `30d` filters, budget config, workflow & provider breakdowns | Passed | `apps/client/test/usage_and_chat_test.dart` |
| Agentic AI | `software_dev`, `interview_prep`, `research_analysis`, allowlisted tools, approval gate, cancel, retry | Passed | `apps/api/test_agent_and_pricing.py`, `apps/api/test_release_candidate.py`, `apps/client/test/usage_and_chat_test.dart` |
| CodeAtlas MVP | Feature-flagged static analysis (Python/Dart/JS/TS), path-traversal/secret rejection, consent gate | Passed | `apps/api/test_release_candidate.py`, `apps/client/test/usage_and_chat_test.dart` |
| Responsive UI | Desktop sidebar, mobile drawer, 320px/390px/1440px widths, text scaling, zero overflow | Passed | `apps/client/test/widget_test.dart`, `apps/client/test/editor_test.dart` |
| Security & Readiness | `GET /ready`, `X-Request-ID`, structured logs without secrets, server-side keys | Passed | `apps/api/test_release_candidate.py`, `SECURITY.md` |
| Web & Android Builds | `flutter build web --no-web-resources-cdn`, `flutter build apk --debug` | Passed | Verified in `apps/client/build/web` and `app-debug.apk` |
| Live & Container Runtime | Live paid Gemini/OpenAI key run, `docker compose up --build`, signed release APK, physical device | Unverified | Requires user credentials, Docker daemon, signing keystore, and physical device |
