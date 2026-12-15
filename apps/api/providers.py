import asyncio
import json
import os
from collections.abc import AsyncIterator
from dataclasses import dataclass
from typing import Literal, Protocol

import httpx
from fastapi import HTTPException

from usage.estimator import estimate_messages_tokens, estimate_tokens


@dataclass
class ProviderUsage:
    input_tokens: int
    output_tokens: int
    total_tokens: int
    is_estimated: bool
    accounting_source: Literal["provider", "estimated", "simulated"]
    provider: str
    model: str


@dataclass
class ProviderResult:
    content: str
    usage: ProviderUsage


class Provider(Protocol):
    def stream(self, messages: list[dict[str, str]]) -> AsyncIterator[str]: ...

    async def reply(self, messages: list[dict[str, str]]) -> str: ...


class MockProvider:
    name = "mock"

    def current_model(self) -> str:
        return "mock-deterministic"

    async def stream(self, messages: list[dict[str, str]]) -> AsyncIterator[str]:
        content = await self.reply(messages)
        for start in range(0, len(content), 12):
            await asyncio.sleep(0.07)
            yield content[start : start + 12]

    async def stream_with_usage(
        self, messages: list[dict[str, str]], usage_out: dict
    ) -> AsyncIterator[str]:
        chunks: list[str] = []
        async for chunk in self.stream(messages):
            chunks.append(chunk)
            yield chunk
        full = "".join(chunks)
        in_tok = estimate_messages_tokens(messages)
        out_tok = estimate_tokens(full)
        usage_out["usage"] = ProviderUsage(
            input_tokens=in_tok,
            output_tokens=out_tok,
            total_tokens=in_tok + out_tok,
            is_estimated=True,
            accounting_source="simulated",
            provider="mock",
            model=self.current_model(),
        )

    async def reply(self, messages: list[dict[str, str]]) -> str:
        return "[Mock demo] Received your message:\n" + messages[-1]["content"][:500]

    async def reply_with_usage(self, messages: list[dict[str, str]]) -> ProviderResult:
        content = await self.reply(messages)
        in_tok = estimate_messages_tokens(messages)
        out_tok = estimate_tokens(content)
        return ProviderResult(
            content=content,
            usage=ProviderUsage(
                input_tokens=in_tok,
                output_tokens=out_tok,
                total_tokens=in_tok + out_tok,
                is_estimated=True,
                accounting_source="simulated",
                provider="mock",
                model=self.current_model(),
            ),
        )


class ChatCompletionsProvider:
    name: str
    key_variable: str
    model_variable: str
    default_model: str
    endpoint: str
    token_limit_field: str

    def __init__(self, transport: httpx.AsyncBaseTransport | None = None):
        self.transport = transport

    def current_model(self) -> str:
        return os.getenv(self.model_variable, self.default_model)

    def _headers(self) -> dict[str, str]:
        key = os.getenv(self.key_variable)
        if not key:
            raise HTTPException(503, f"Configure {self.key_variable} on the server.")
        return {"Authorization": f"Bearer {key}"}

    def _body(self, messages, max_tokens: int | None = None):
        limit = max_tokens if max_tokens is not None else 800
        return {"model": self.current_model(), "messages": messages, self.token_limit_field: limit}

    def _extract_usage(
        self, raw_usage: dict | None, messages: list[dict[str, str]], reply_text: str
    ) -> ProviderUsage:
        model = self.current_model()
        provider_key = self.name.lower()
        if isinstance(raw_usage, dict):
            in_tok = raw_usage.get("prompt_tokens", raw_usage.get("input_tokens"))
            out_tok = raw_usage.get("completion_tokens", raw_usage.get("output_tokens"))
            tot_tok = raw_usage.get("total_tokens")
            if isinstance(in_tok, int) and isinstance(out_tok, int):
                total = tot_tok if isinstance(tot_tok, int) else (in_tok + out_tok)
                return ProviderUsage(
                    input_tokens=max(0, in_tok),
                    output_tokens=max(0, out_tok),
                    total_tokens=max(0, total),
                    is_estimated=False,
                    accounting_source="provider",
                    provider=provider_key,
                    model=model,
                )
        in_est = estimate_messages_tokens(messages)
        out_est = estimate_tokens(reply_text)
        return ProviderUsage(
            input_tokens=in_est,
            output_tokens=out_est,
            total_tokens=in_est + out_est,
            is_estimated=True,
            accounting_source="estimated",
            provider=provider_key,
            model=model,
        )

    def _check(self, response):
        if response.status_code == 401:
            raise HTTPException(503, f"{self.name} rejected the server API key. Check {self.key_variable}.")
        if response.status_code in (403, 404):
            raise HTTPException(502, f"Check the server's {self.name} model and project permissions.")
        if response.status_code == 429:
            raise HTTPException(429, "Provider rate or quota limit reached.")
        if response.status_code == 503:
            raise HTTPException(503, f"{self.name} is temporarily unavailable. Retry in a moment.")
        if response.is_error:
            raise HTTPException(502, "Provider rejected the request. Check server configuration.")

    async def stream(self, messages: list[dict[str, str]]) -> AsyncIterator[str]:
        async for chunk in self.stream_with_usage(messages, {}):
            yield chunk

    async def stream_with_usage(
        self, messages: list[dict[str, str]], usage_out: dict, max_tokens: int | None = None
    ) -> AsyncIterator[str]:
        chunks: list[str] = []
        raw_usage: dict | None = None
        payload = {
            **self._body(messages, max_tokens=max_tokens),
            "stream": True,
            "stream_options": {"include_usage": True},
        }
        async with httpx.AsyncClient(timeout=25, transport=self.transport) as client:
            async with client.stream("POST", self.endpoint, headers=self._headers(), json=payload) as response:
                self._check(response)
                async for line in response.aiter_lines():
                    if not line.startswith("data:"):
                        continue
                    data = line[5:].strip()
                    if data == "[DONE]":
                        usage_out["usage"] = self._extract_usage(raw_usage, messages, "".join(chunks))
                        return
                    try:
                        event = json.loads(data)
                        if "error" in event:
                            raise ValueError()
                        if isinstance(event.get("usage"), dict):
                            raw_usage = event["usage"]
                        for choice in event.get("choices") or []:
                            content = choice["delta"].get("content")
                            if isinstance(content, str) and content:
                                chunks.append(content)
                                yield content
                    except (ValueError, KeyError, TypeError, AttributeError):
                        raise HTTPException(502, "Provider returned an invalid stream.") from None
                raise HTTPException(502, "Reply stream was interrupted.")

    async def reply(self, messages: list[dict[str, str]]) -> str:
        result = await self.reply_with_usage(messages)
        return result.content

    async def reply_with_usage(
        self, messages: list[dict[str, str]], max_tokens: int | None = None
    ) -> ProviderResult:
        async with httpx.AsyncClient(timeout=25, transport=self.transport) as client:
            response = await client.post(
                self.endpoint, headers=self._headers(), json=self._body(messages, max_tokens=max_tokens)
            )
        self._check(response)
        try:
            payload = response.json()
            content = payload["choices"][0]["message"]["content"]
            if isinstance(content, str) and content.strip():
                cleaned = content.strip()[:8000]
                usage = self._extract_usage(payload.get("usage"), messages, cleaned)
                return ProviderResult(content=cleaned, usage=usage)
        except (ValueError, IndexError, KeyError, TypeError):
            pass
        raise HTTPException(502, "Provider returned an empty or invalid reply.")



class OpenAIProvider(ChatCompletionsProvider):
    name = "OpenAI"
    key_variable = "OPENAI_API_KEY"
    model_variable = "OPENAI_MODEL"
    default_model = "gpt-4o-mini"
    endpoint = "https://api.openai.com/v1/chat/completions"
    token_limit_field = "max_completion_tokens"


class GeminiProvider(ChatCompletionsProvider):
    name = "Gemini"
    key_variable = "GEMINI_API_KEY"
    model_variable = "GEMINI_MODEL"
    default_model = "gemini-3.5-flash-lite"
    endpoint = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
    token_limit_field = "max_tokens"
