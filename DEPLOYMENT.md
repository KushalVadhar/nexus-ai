# Deployment Guide

## Local / Docker Compose (Mock Mode — Zero Credentials Required)

```powershell
docker compose up --build
```

The FastAPI service starts on `http://localhost:8000` with `AI_PROVIDER=mock`, persistent SQLite volume `nexus_data` mounted at `/app/.local`, and an automatic `/health` check.

## Environment Variables (`apps/api/.env`)

Copy `apps/api/.env.example` to `apps/api/.env`:

- `AI_PROVIDER`: `mock` (default), `gemini`, or `openai`
- `GEMINI_API_KEY` / `GEMINI_MODEL`: Server-side Google AI Studio credentials
- `OPENAI_API_KEY` / `OPENAI_MODEL`: Server-side OpenAI credentials
- `WEB_ORIGIN`: Allowed CORS origin (e.g. `https://app.example.com`)
- `NEXUS_DAILY_TOKEN_BUDGET`: Application-enforced daily token cap (default `100000`)
- `NEXUS_RPM_LIMIT` / `NEXUS_RPD_LIMIT` / `NEXUS_MAX_CONCURRENT_REQUESTS`: Rate limits
- `NEXUS_MODEL_PRICING_JSON`: Optional JSON map for cost estimation
- `NEXUS_ENABLE_CODEATLAS`: `true` (default) or `false`

## Health & Readiness Endpoints

- `GET /health`: Liveness check returning configured provider without calling upstream APIs.
- `GET /ready`: Readiness check verifying SQLite connectivity (`usage_db` and `studio_db`).

## Database Persistence & Migrations

SQLite databases (`studio.sqlite3`, `usage.sqlite3`, `agent.sqlite3`) are initialized automatically on startup in `apps/api/.local/` (or `NEXUS_STUDIO_DB`, `NEXUS_USAGE_DB`, `NEXUS_AGENT_DB`). Schema migrations are idempotent (`CREATE TABLE IF NOT EXISTS` and column checks). Back up the `.local/` directory before upgrading.

## Frontend Builds

- **Web Release**: `flutter build web --no-web-resources-cdn --dart-define=API_BASE_URL=https://api.example.com`
- **Android Debug APK**: `flutter build apk --debug --dart-define=API_BASE_URL=http://10.0.2.2:8000`
- **Android Release APK**: Configure signing in `apps/client/android/` and pass `--dart-define=API_BASE_URL=https://api.example.com` (HTTPS is enforced in release builds).

## Monetization & Multi-Tenant Readiness Notes

Nexus AI currently runs as a single-tenant loopback/self-hosted service. Moving to a multi-tenant commercial deployment requires:
1. User authentication (JWT/OAuth) and per-user `user_id` scoping in `UsageLedger`, `AgentLedger`, and `Ledger`.
2. Migrating SQLite to PostgreSQL for multi-worker concurrency and Redis for distributed rate limiting.
3. Tiered plan quotas (Free/Pro token budgets, BYOK encrypted vault, CodeAtlas repo limits, team analytics).
