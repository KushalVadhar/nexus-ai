"""In-process request rate limiting, concurrency bounds, and duplicate submission guard."""

import asyncio
import hashlib
import json
import time
from collections import deque


class RequestRejected(Exception):
    def __init__(self, status_code: int, detail: str):
        super().__init__(detail)
        self.status_code = status_code
        self.detail = detail


class RequestGuard:
    """Enforces RPM, concurrent request cap, and short-window duplicate prevention."""

    def __init__(self, rpm: int = 30, max_concurrent: int = 4, duplicate_window_seconds: float = 2.0):
        self.rpm = rpm
        self.max_concurrent = max_concurrent
        self.duplicate_window_seconds = duplicate_window_seconds
        self._lock = asyncio.Lock()
        self._rpm_timestamps: deque[float] = deque()
        self._in_flight_keys: set[str] = set()
        self._recent_keys: dict[str, float] = {}
        self._active_count = 0

    def configure(self, *, rpm: int | None = None, max_concurrent: int | None = None, duplicate_window_seconds: float | None = None):
        if rpm is not None:
            self.rpm = rpm
        if max_concurrent is not None:
            self.max_concurrent = max_concurrent
        if duplicate_window_seconds is not None:
            self.duplicate_window_seconds = duplicate_window_seconds

    @staticmethod
    def fingerprint(source: str, payload: object) -> str:
        raw = json.dumps({"source": source, "payload": payload}, sort_keys=True, separators=(",", ":"))
        return hashlib.sha256(raw.encode("utf-8")).hexdigest()

    async def acquire(self, request_key: str | None = None) -> None:
        now = time.monotonic()
        async with self._lock:
            # Prune sliding 60s window
            cutoff = now - 60.0
            while self._rpm_timestamps and self._rpm_timestamps[0] < cutoff:
                self._rpm_timestamps.popleft()

            # Prune expired duplicate keys
            if self.duplicate_window_seconds > 0:
                expired = [k for k, ts in self._recent_keys.items() if now - ts >= self.duplicate_window_seconds]
                for k in expired:
                    del self._recent_keys[k]

            if request_key is not None:
                if request_key in self._in_flight_keys:
                    raise RequestRejected(429, "Duplicate request is already in progress.")
                if request_key in self._recent_keys:
                    raise RequestRejected(429, "Duplicate request submitted too quickly. Wait a moment.")

            if self._active_count >= self.max_concurrent:
                raise RequestRejected(429, f"Too many concurrent requests (limit {self.max_concurrent}).")

            if len(self._rpm_timestamps) >= self.rpm:
                raise RequestRejected(429, f"Rate limit exceeded ({self.rpm} requests/minute).")

            self._rpm_timestamps.append(now)
            self._active_count += 1
            if request_key is not None:
                self._in_flight_keys.add(request_key)

    async def release(
        self, request_key: str | None = None, *, succeeded: bool = True, record_recent: bool = True
    ) -> None:
        now = time.monotonic()
        async with self._lock:
            self._active_count = max(0, self._active_count - 1)
            if request_key is not None:
                self._in_flight_keys.discard(request_key)
                # Only remember recent key on success when requested so failed requests can be retried immediately.
                if succeeded and record_recent and self.duplicate_window_seconds > 0:
                    self._recent_keys[request_key] = now
