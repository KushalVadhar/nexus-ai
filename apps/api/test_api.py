import json
import os
import unittest
from unittest.mock import patch

import httpx

from main import app, providers
from providers import GeminiProvider, OpenAIProvider


class ChatTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        )
        self.addAsyncCleanup(self.client.aclose)
        mode = patch("main.mode", "mock")
        mode.start()
        self.addCleanup(mode.stop)

    async def test_mock_chat_and_health(self):
        health = await self.client.get("/health")
        self.assertEqual(health.json(), {"status": "ok", "provider": "mock"})
        response = await self.client.post("/chat", json={
            "messages": [{"role": "user", "content": "Hello"}]
        })
        self.assertEqual(response.json(), {"role": "assistant", "content": "[Mock demo] Received your message:\nHello"})

    async def test_invalid_context(self):
        message = {"role": "user", "content": "x" * 8000}
        for messages in ([], [message] * 5, [message] * 21,
                         [{"role": "assistant", "content": "hi"}],
                         [{"role": "user", "content": " " }]):
            with self.subTest(count=len(messages)):
                response = await self.client.post("/chat", json={"messages": messages})
                self.assertEqual(response.status_code, 422)

    async def test_missing_key_is_actionable(self):
        with patch("main.mode", "openai"), patch.dict(os.environ, {"OPENAI_API_KEY": ""}):
            response = await self.client.post("/chat", json={
                "messages": [{"role": "user", "content": "hello"}]
            })
        self.assertEqual(response.status_code, 503)
        self.assertIn("OPENAI_API_KEY", response.json()["detail"])

    async def post_to_openai(self, messages, handler):
        provider = OpenAIProvider(httpx.MockTransport(handler))
        with (
            patch("main.mode", "openai"),
            patch.dict(providers, {"openai": provider}),
            patch.dict(os.environ, {"OPENAI_API_KEY": "test-only", "OPENAI_MODEL": "test-model"}),
        ):
            return await self.client.post("/chat", json={"messages": messages})

    async def test_workflow_reaches_provider_with_history(self):
        messages = [
            {"role": "user", "content": "I am preparing a release note."},
            {"role": "assistant", "content": "What changed?"},
            {"role": "user", "content": "Summarize in three bullets.\n\nAndroid retry now works."},
        ]

        def complete(request):
            self.assertEqual(request.method, "POST")
            self.assertEqual(str(request.url), "https://api.openai.com/v1/chat/completions")
            self.assertEqual(request.headers["authorization"], "Bearer test-only")
            body = json.loads(request.content)
            self.assertEqual(body["messages"], messages)
            self.assertEqual(body["model"], "test-model")
            return httpx.Response(200, json={"choices": [{"message": {"content": " Android retry works. "}}]})

        response = await self.post_to_openai(messages, complete)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {"role": "assistant", "content": "Android retry works."})

    async def test_provider_failures_have_safe_actionable_errors(self):
        messages = [{"role": "user", "content": "Hello"}]
        for upstream, expected, detail in [
            (401, 503, "API key"),
            (403, 502, "permissions"),
            (404, 502, "model"),
            (429, 429, "quota"),
            (500, 502, "Provider rejected"),
            (200, 502, "invalid reply"),
        ]:
            with self.subTest(upstream=upstream):
                response = await self.post_to_openai(
                    messages, lambda _: httpx.Response(upstream, text="private upstream diagnostic")
                )
                self.assertEqual(response.status_code, expected)
                self.assertIn(detail, response.json()["detail"])
                self.assertNotIn("private upstream diagnostic", response.text)

    async def test_provider_timeout(self):
        def timeout(request):
            raise httpx.ReadTimeout("read deadline", request=request)

        response = await self.post_to_openai([{"role": "user", "content": "Hello"}], timeout)
        self.assertEqual(response.status_code, 504)

    async def test_gemini_stream_emits_content_and_completion(self):
        def handler(request):
            self.assertEqual(request.url.host, "generativelanguage.googleapis.com")
            self.assertEqual(request.headers["authorization"], "Bearer fixture")
            self.assertTrue(json.loads(request.content)["stream"])
            return httpx.Response(200, text='data: {"choices":[{"delta":{"content":"Friday"}}]}\n\ndata: [DONE]\n\n')

        with patch("main.mode", "gemini"), patch.dict(os.environ, {"GEMINI_API_KEY": "fixture"}), patch.dict(
            providers, {"gemini": GeminiProvider(httpx.MockTransport(handler))}
        ):
            response = await self.client.post("/chat/stream", json={"messages": [{"role":"user","content":"When?"}]})
        self.assertEqual([json.loads(line) for line in response.text.splitlines()], [{"delta":"Friday"},{"done":True}])
