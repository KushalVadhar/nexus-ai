# Portfolio & Interview Assets

## Resume Project Description
**Nexus AI — Full-Stack AI Engineering Platform & Visual Workflow Studio** (Flutter, Dart, Python, FastAPI, SQLite)

## Resume Bullet Points
- Architected a cross-platform AI productivity platform (Flutter Web/Android + FastAPI) featuring a visual node-graph Workflow Studio, streaming chat, usage analytics, and a bounded multi-step coding agent.
- Built a standalone `TokenOptimizer` engine with `fast`/`balanced`/`deep` modes, extractive history summarization, and workflow prompt compression, achieving up to 76%–87% input token reduction in deterministic benchmarks with sub-millisecond overhead.
- Engineered atomic SQLite token budget enforcement (`BEGIN IMMEDIATE` reservations + post-call reconciliation), `RequestGuard` rate/concurrency/duplicate limiting, and idempotent `request_id` usage tracking distinguishing provider-measured vs. estimated tokens.
- Implemented a controlled Agentic AI runner with allowlisted read-only tools, step/token/timeout bounds, human-approval gates, and a feature-flagged static `CodeAtlas` analyzer with path-traversal and secret-exclusion safeguards.

## 30-Second Pitch
"Nexus AI is a production-oriented AI engineering platform built with Flutter and FastAPI. Unlike basic chat wrappers, it enforces server-side daily token budgets with atomic SQLite reservations, reduces prompt bloat with a modular context-optimization engine, runs visual node-graph workflows, and includes a bounded coding agent with allowlisted tools and human approval gates."

## 2-Minute Technical Walkthrough
1. **Frontend**: Flutter Web & Android sharing one codebase, `ChangeNotifier` state, responsive drawer/sidebar layouts, fenced code rendering, and a Usage & Token Analytics dashboard.
2. **Backend & Provider Abstraction**: FastAPI with `MockProvider`, `GeminiProvider`, and `OpenAIProvider`, NDJSON streaming, `X-Request-ID` structured logging, and `/health` + `/ready` probes.
3. **Token & Cost Control**: `UsageLedger` reserves worst-case tokens atomically before provider calls and reconciles actual usage afterward, with UTC midnight resets and `RequestGuard` RPM/concurrency protection.
4. **Optimization & Agents**: `TokenOptimizer` trims/summarizes older turns without dropping the active user instruction, while `AgentRunner` executes Plan → Allowlisted Tools → Solution → Self-Review within strict step, token, and timeout caps.
