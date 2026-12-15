import asyncio
import json
import logging
import os
import time
from contextlib import aclosing, asynccontextmanager
from pathlib import Path
from typing import Annotated, Literal
from uuid import uuid4

import httpx
from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator

from agent.routes import router as agent_router
from agent.runner import AgentRunner
from agent.storage import AgentLedger
from codeatlas.routes import router as codeatlas_router
from optimizer import OptimizationConfig, TokenOptimizer
from providers import GeminiProvider, MockProvider, OpenAIProvider, Provider, ProviderUsage
from studio.engine import Engine
from studio.routes import router as studio_router
from studio.storage import Ledger
from usage.estimator import estimate_messages_tokens, estimate_tokens
from usage.limiter import RequestGuard, RequestRejected
from usage.models import OptimizationMetrics, TokenUsage
from usage.routes import get_request_guard, get_usage_ledger, router as usage_router
from usage.storage import BudgetExceededError, UsageLedger

logger = logging.getLogger("nexus_api")
if not logger.handlers:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")

load_dotenv(Path(__file__).with_name(".env"))
mode = os.getenv("AI_PROVIDER", "mock")
providers: dict[str, Provider] = {"mock": MockProvider(), "openai": OpenAIProvider(), "gemini": GeminiProvider()}
if mode not in providers:
    raise ValueError("AI_PROVIDER must be mock, gemini, or openai")


@asynccontextmanager
async def lifespan(application):
    studio_path = Path(os.getenv("NEXUS_STUDIO_DB", Path(__file__).with_name(".local") / "studio.sqlite3"))
    usage_path = Path(os.getenv("NEXUS_USAGE_DB", Path(__file__).with_name(".local") / "usage.sqlite3"))
    agent_path = Path(os.getenv("NEXUS_AGENT_DB", Path(__file__).with_name(".local") / "agent.sqlite3"))
    usage_ledger = UsageLedger(usage_path)
    application.state.usage_ledger = usage_ledger
    application.state.providers = providers
    application.state.request_guard = RequestGuard(
        rpm=usage_ledger.config.requests_per_minute,
        max_concurrent=usage_ledger.config.max_concurrent_requests,
        duplicate_window_seconds=usage_ledger.config.duplicate_window_seconds,
    )
    application.state.engine = Engine(Ledger(studio_path), usage_ledger=usage_ledger, providers=providers)
    application.state.agent_runner = AgentRunner(
        AgentLedger(agent_path), usage_ledger=usage_ledger, providers=providers
    )
    try:
        yield
    finally:
        await application.state.agent_runner.close()
        await application.state.engine.close()


app = FastAPI(title="Nexus AI", version="1.0.0", lifespan=lifespan)
app.include_router(studio_router)
app.include_router(usage_router)
app.include_router(agent_router)
app.include_router(codeatlas_router)


class _StructuredLogMiddleware:
    def __init__(self, asgi_app):
        self.app = asgi_app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        started = time.perf_counter()
        status_code = 500
        req_id = uuid4().hex[:12]

        async def send_wrapper(message):
            nonlocal status_code
            if message["type"] == "http.response.start":
                status_code = message["status"]
                headers = list(message.get("headers") or [])
                headers.append((b"x-request-id", req_id.encode("ascii")))
                message["headers"] = headers
            await send(message)

        try:
            await self.app(scope, receive, send_wrapper)
        finally:
            elapsed_ms = round((time.perf_counter() - started) * 1000.0, 2)
            logger.info(
                json.dumps(
                    {
                        "request_id": req_id,
                        "method": scope.get("method", ""),
                        "path": scope.get("path", ""),
                        "status": status_code,
                        "provider": mode,
                        "latency_ms": elapsed_ms,
                    }
                )
            )


app.add_middleware(_StructuredLogMiddleware)
app.add_middleware(
    CORSMiddleware,
    allow_origins=[os.getenv("WEB_ORIGIN", "http://localhost:5173")],
    allow_methods=["GET", "POST", "PUT", "DELETE"],
    allow_headers=["Content-Type"],
)


class Message(BaseModel):
    model_config = ConfigDict(extra="forbid")
    role: Literal["user", "assistant"]
    content: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=8000)]


class ChatRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    messages: list[Message] = Field(min_length=1, max_length=20)
    conversation_id: str | None = Field(default=None, max_length=80)
    workflow: str | None = Field(default=None, max_length=80)
    request_id: str | None = Field(default=None, max_length=64)
    optimize: bool = False
    optimization_mode: Literal["fast", "balanced", "deep"] = "balanced"
    include_usage: bool = False

    @model_validator(mode="after")
    def validate_context(self):
        if self.messages[-1].role != "user":
            raise ValueError("Last message must be from the user")
        if sum(len(m.content) for m in self.messages) > 32000:
            raise ValueError("Context exceeds 32000 characters")
        return self


class Reply(BaseModel):
    role: Literal["assistant"] = "assistant"
    content: str
    usage: TokenUsage | None = None
    optimization: OptimizationMetrics | None = None


@app.get("/health")
def health():
    return {"status": "ok", "provider": mode}


@app.get("/ready")
def ready(request: Request):
    checks: dict[str, str] = {}
    try:
        get_usage_ledger(request).budget_status()
        checks["usage_db"] = "ok"
    except Exception:
        checks["usage_db"] = "error"
    try:
        engine = getattr(request.app.state, "engine", None)
        if engine is not None:
            engine.ledger.workflows()
        checks["studio_db"] = "ok"
    except Exception:
        checks["studio_db"] = "error"
    if any(v != "ok" for v in checks.values()):
        raise HTTPException(503, {"status": "not_ready", "checks": checks})
    return {"status": "ready", "version": "1.0.0", "provider": mode, "checks": checks}


def _prepare_messages(body: ChatRequest, max_chars: int, default_max_output: int):
    raw = [m.model_dump() for m in body.messages]
    if not body.optimize:
        orig = estimate_messages_tokens(raw)
        return raw, None, orig, default_max_output
    cfg = OptimizationConfig.for_mode(body.optimization_mode, max_input_chars=max_chars)
    optimizer = TokenOptimizer(cfg)
    opt = optimizer.optimize(raw, workflow=body.workflow)
    metrics = OptimizationMetrics(
        original_input_tokens=opt.original_input_tokens,
        optimized_input_tokens=opt.optimized_input_tokens,
        tokens_saved=opt.tokens_saved,
        reduction_pct=opt.reduction_pct,
        latency_ms=opt.latency_ms,
        applied_techniques=opt.applied_techniques,
    )
    return opt.messages, metrics, opt.optimized_input_tokens, cfg.max_output_tokens


def _provider_model(provider: Provider) -> str:
    return provider.current_model() if hasattr(provider, "current_model") else mode


@app.post("/chat", response_model=Reply, response_model_exclude_none=True)
async def chat(body: ChatRequest, request: Request) -> Reply:
    ledger = get_usage_ledger(request)
    guard = get_request_guard(request)
    payload_messages, opt_metrics, est_input, max_out = _prepare_messages(
        body, ledger.config.max_input_chars, ledger.config.max_output_tokens
    )
    req_key = guard.fingerprint(
        "chat",
        {
            "mode": mode,
            "optimization_mode": body.optimization_mode,
            "conversation_id": body.conversation_id,
            "messages": payload_messages,
        },
    )

    try:
        await guard.acquire(req_key)
    except RequestRejected as exc:
        raise HTTPException(exc.status_code, exc.detail) from None

    reservation_id: str | None = None
    succeeded = False
    started = time.perf_counter()
    provider = providers[mode]
    try:
        try:
            reserved_est = est_input + max_out
            reservation_id = ledger.reserve_budget(reserved_est)
        except BudgetExceededError as exc:
            raise HTTPException(429, exc.detail) from None

        async with asyncio.timeout(30):
            if hasattr(provider, "reply_with_usage"):
                if hasattr(provider, "endpoint"):
                    result = await provider.reply_with_usage(payload_messages, max_tokens=max_out)
                else:
                    result = await provider.reply_with_usage(payload_messages)
                content = result.content
                usage = result.usage
            else:
                content = await provider.reply(payload_messages)
                out_est = estimate_tokens(content)
                usage = ProviderUsage(
                    input_tokens=est_input,
                    output_tokens=out_est,
                    total_tokens=est_input + out_est,
                    is_estimated=True,
                    accounting_source="simulated" if mode == "mock" else "estimated",
                    provider=mode,
                    model=_provider_model(provider),
                )

        latency_ms = (time.perf_counter() - started) * 1000.0
        ledger.reconcile(
            reservation_id,
            source="chat",
            provider=usage.provider,
            model=usage.model,
            status="completed",
            input_tokens=usage.input_tokens,
            output_tokens=usage.output_tokens,
            total_tokens=usage.total_tokens,
            is_estimated=usage.is_estimated,
            accounting_source=usage.accounting_source,
            conversation_id=body.conversation_id,
            workflow=body.workflow,
            original_input_tokens=opt_metrics.original_input_tokens if opt_metrics else est_input,
            optimized_input_tokens=opt_metrics.optimized_input_tokens if opt_metrics else est_input,
            tokens_saved=opt_metrics.tokens_saved if opt_metrics else 0,
            latency_ms=latency_ms,
            request_id=body.request_id,
        )
        succeeded = True
        return Reply(
            content=content,
            usage=TokenUsage(
                input_tokens=usage.input_tokens,
                output_tokens=usage.output_tokens,
                total_tokens=usage.total_tokens,
                is_estimated=usage.is_estimated,
                accounting_source=usage.accounting_source,
                provider=usage.provider,
                model=usage.model,
            )
            if body.include_usage
            else None,
            optimization=opt_metrics if body.include_usage else None,
        )
    except HTTPException as exc:
        if reservation_id is not None:
            ledger.reconcile(
                reservation_id,
                source="chat",
                provider=mode,
                model=_provider_model(provider),
                status="failed",
                conversation_id=body.conversation_id,
                workflow=body.workflow,
                latency_ms=(time.perf_counter() - started) * 1000.0,
                error_code=str(exc.status_code),
            )
        raise
    except (TimeoutError, httpx.TimeoutException):
        if reservation_id is not None:
            ledger.reconcile(
                reservation_id,
                source="chat",
                provider=mode,
                model=_provider_model(provider),
                status="failed",
                conversation_id=body.conversation_id,
                workflow=body.workflow,
                latency_ms=(time.perf_counter() - started) * 1000.0,
                error_code="504",
            )
        raise HTTPException(504, "Provider timed out. Retry your message.") from None
    except httpx.RequestError:
        if reservation_id is not None:
            ledger.reconcile(
                reservation_id,
                source="chat",
                provider=mode,
                model=_provider_model(provider),
                status="failed",
                conversation_id=body.conversation_id,
                workflow=body.workflow,
                latency_ms=(time.perf_counter() - started) * 1000.0,
                error_code="502",
            )
        raise HTTPException(502, "Could not reach the AI provider.") from None
    finally:
        await guard.release(req_key, succeeded=succeeded, record_recent=body.conversation_id is not None)


@app.post("/chat/stream")
async def stream_chat(body: ChatRequest, request: Request):
    ledger = get_usage_ledger(request)
    guard = get_request_guard(request)
    payload_messages, opt_metrics, est_input, max_out = _prepare_messages(
        body, ledger.config.max_input_chars, ledger.config.max_output_tokens
    )
    req_key = guard.fingerprint(
        "chat_stream",
        {
            "mode": mode,
            "optimization_mode": body.optimization_mode,
            "conversation_id": body.conversation_id,
            "messages": payload_messages,
        },
    )

    try:
        await guard.acquire(req_key)
    except RequestRejected as exc:
        raise HTTPException(exc.status_code, exc.detail) from None

    try:
        reservation_id = ledger.reserve_budget(est_input + max_out)
    except BudgetExceededError as exc:
        await guard.release(req_key, succeeded=False)
        raise HTTPException(429, exc.detail) from None

    provider = providers[mode]

    async def events():
        length = 0
        has_text = False
        succeeded = False
        started = time.perf_counter()
        chunks: list[str] = []
        usage_out: dict = {}
        try:
            async with asyncio.timeout(30):
                stream_iter = (
                    provider.stream_with_usage(payload_messages, usage_out, max_tokens=max_out)
                    if hasattr(provider, "stream_with_usage") and hasattr(provider, "endpoint")
                    else provider.stream_with_usage(payload_messages, usage_out)
                    if hasattr(provider, "stream_with_usage")
                    else provider.stream(payload_messages)
                )
                async with aclosing(stream_iter) as stream:
                    async for chunk in stream:
                        text = chunk[: 8000 - length]
                        length += len(text)
                        has_text |= bool(text.strip())
                        chunks.append(text)
                        yield json.dumps({"delta": text}) + "\n"
                        if length >= 8000:
                            break
            if not has_text:
                raise HTTPException(502, "Provider returned an empty reply.")

            usage: ProviderUsage | None = usage_out.get("usage")
            if usage is None:
                out_est = estimate_tokens("".join(chunks))
                usage = ProviderUsage(
                    input_tokens=est_input,
                    output_tokens=out_est,
                    total_tokens=est_input + out_est,
                    is_estimated=True,
                    accounting_source="simulated" if mode == "mock" else "estimated",
                    provider=mode,
                    model=_provider_model(provider),
                )
            ledger.reconcile(
                reservation_id,
                source="chat_stream",
                provider=usage.provider,
                model=usage.model,
                status="completed",
                input_tokens=usage.input_tokens,
                output_tokens=usage.output_tokens,
                total_tokens=usage.total_tokens,
                is_estimated=usage.is_estimated,
                accounting_source=usage.accounting_source,
                conversation_id=body.conversation_id,
                workflow=body.workflow,
                original_input_tokens=opt_metrics.original_input_tokens if opt_metrics else est_input,
                optimized_input_tokens=opt_metrics.optimized_input_tokens if opt_metrics else est_input,
                tokens_saved=opt_metrics.tokens_saved if opt_metrics else 0,
                latency_ms=(time.perf_counter() - started) * 1000.0,
                request_id=body.request_id,
            )
            succeeded = True
            if body.include_usage:
                done_payload = {
                    "done": True,
                    "usage": {
                        "input_tokens": usage.input_tokens,
                        "output_tokens": usage.output_tokens,
                        "total_tokens": usage.total_tokens,
                        "is_estimated": usage.is_estimated,
                        "accounting_source": usage.accounting_source,
                        "provider": usage.provider,
                        "model": usage.model,
                    },
                }
                if opt_metrics is not None:
                    done_payload["optimization"] = opt_metrics.model_dump()
                yield json.dumps(done_payload) + "\n"
            else:
                yield '{"done":true}\n'
        except asyncio.CancelledError:
            partial = "".join(chunks)
            out_est = estimate_tokens(partial)
            ledger.reconcile(
                reservation_id,
                source="chat_stream",
                provider=mode,
                model=_provider_model(provider),
                status="cancelled",
                input_tokens=est_input,
                output_tokens=out_est,
                total_tokens=est_input + out_est,
                is_estimated=True,
                accounting_source="simulated" if mode == "mock" else "estimated",
                conversation_id=body.conversation_id,
                workflow=body.workflow,
                latency_ms=(time.perf_counter() - started) * 1000.0,
            )
            raise
        except HTTPException as exc:
            ledger.reconcile(
                reservation_id,
                source="chat_stream",
                provider=mode,
                model=_provider_model(provider),
                status="failed",
                conversation_id=body.conversation_id,
                workflow=body.workflow,
                latency_ms=(time.perf_counter() - started) * 1000.0,
                error_code=str(exc.status_code),
            )
            yield json.dumps({"error": exc.detail}) + "\n"
        except (TimeoutError, httpx.TimeoutException):
            ledger.reconcile(
                reservation_id,
                source="chat_stream",
                provider=mode,
                model=_provider_model(provider),
                status="failed",
                conversation_id=body.conversation_id,
                workflow=body.workflow,
                latency_ms=(time.perf_counter() - started) * 1000.0,
                error_code="504",
            )
            yield '{"error":"Provider timed out. Retry your message."}\n'
        except httpx.RequestError:
            ledger.reconcile(
                reservation_id,
                source="chat_stream",
                provider=mode,
                model=_provider_model(provider),
                status="failed",
                conversation_id=body.conversation_id,
                workflow=body.workflow,
                latency_ms=(time.perf_counter() - started) * 1000.0,
                error_code="502",
            )
            yield '{"error":"Could not reach the AI provider."}\n'
        finally:
            await guard.release(req_key, succeeded=succeeded, record_recent=body.conversation_id is not None)

    return StreamingResponse(
        events(),
        media_type="application/x-ndjson",
        headers={"Cache-Control": "no-store", "X-Accel-Buffering": "no"},
    )
