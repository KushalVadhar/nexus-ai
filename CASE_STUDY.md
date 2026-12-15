# Technical Case Study: Nexus AI

## Problem Statement
Most AI chat prototypes wrap an LLM API with minimal state management, no server-side token budget enforcement, no visibility into context-window waste, and no guardrails on multi-step agent execution. Nexus AI was built to demonstrate production-grade full-stack AI engineering: deterministic workflow orchestration, measurable token optimization, atomic budget enforcement, and bounded agentic execution.

## Architecture Overview
- **Frontend (`apps/client/`)**: Flutter (Web & Android) using `ChangeNotifier` state management (`Workspace`, `StudioController`, `SettingsController`) with responsive layouts (`WorkspaceLayout`) and `SharedPreferencesAsync` device-local persistence.
- **Backend (`apps/api/`)**: Modular FastAPI application with pure-ASGI structured request logging (`X-Request-ID`), SQLite WAL ledgers (`studio.sqlite3`, `usage.sqlite3`, `agent.sqlite3`), and a protocol-based provider abstraction (`MockProvider`, `GeminiProvider`, `OpenAIProvider`).

## Key Engineering Decisions & Trade-offs
1. **Atomic Token Reservations (`BEGIN IMMEDIATE`)**: Before calling an AI provider, `UsageLedger.reserve_budget()` atomically reserves `estimated_input + max_output` tokens in SQLite, then reconciles against provider-reported usage (or clearly labeled estimates) on completion. Trade-off: SQLite serializes writers cleanly for single-worker deployments; multi-worker hosting would require PostgreSQL row-level locking or Redis.
2. **Modular Context Optimization (`TokenOptimizer`)**: Implemented as a zero-dependency Python package supporting `fast`, `balanced`, and `deep` modes. Combines whitespace normalization, workflow prompt compression, history deduplication, token-aware context trimming, and deterministic extractive summarization of discarded turns—always preserving the latest user instruction.
3. **Controlled Agentic AI (`AgentRunner`)**: Supports `software_dev`, `interview_prep`, and `research_analysis` workflows using strictly allowlisted, read-only tools (`ToolRegistry`), enforcing `max_steps`, `max_tokens`, `timeout_seconds`, cancellation, retry, and an optional `asyncio.Event` human-approval gate.
4. **Deterministic-First CodeAtlas MVP**: Isolates repository analysis behind `NEXUS_ENABLE_CODEATLAS`, uses Python `ast` and static regex parsing before any LLM call, blocks path traversal and `.env`/secret files, and requires explicit `consent_to_send_to_provider=true` before transmitting compact context.

## Verified Results
- **29/29** backend unit, integration, e2e, and security tests passing.
- **18/18** Flutter unit and widget tests passing with **0** `flutter analyze` issues.
- Measurable token reductions up to **76.0%** (`long_conversation` `fast` mode, `0.725 ms` overhead) and **87.9%** (`technical_docs` `fast` mode) with 100% preservation of the final user turn.
