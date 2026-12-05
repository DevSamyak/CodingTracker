"""httpx-backed HttpClient with per-provider async rate limiting and 3-state circuit breaker."""

from __future__ import annotations

import asyncio
import time
from dataclasses import dataclass
from enum import Enum
from typing import Any, Awaitable, Callable, Dict, Mapping, Optional

import httpx

from .errors import CircuitOpenError, UpstreamError, UpstreamHTTPError
from .http import BROWSER_UA

DEFAULT_PROVIDER_INTERVALS: Dict[str, float] = {
    "codeforces": 2.0,     # Codeforces API allows ~1 req / 2s safely
    "leetcode": 0.4,
    "codechef": 1.0,
    "atcoder": 1.0,
    "geeksforgeeks": 1.0,
    "hackerrank": 1.0,
    "topcoder": 1.0,
}


def provider_for_url(url: str) -> str:
    host = (httpx.URL(url).host or "").lower()
    if "codeforces.com" in host:
        return "codeforces"
    if "leetcode.com" in host:
        return "leetcode"
    if "codechef.com" in host:
        return "codechef"
    if "atcoder.jp" in host or "kenkoooo.com" in host:
        return "atcoder"
    if "geeksforgeeks.org" in host:
        return "geeksforgeeks"
    if "hackerrank.com" in host:
        return "hackerrank"
    if "clist.by" in host or "topcoder.com" in host:
        return "topcoder"
    return host or "default"


class CircuitState(str, Enum):
    CLOSED = "CLOSED"
    OPEN = "OPEN"
    HALF_OPEN = "HALF_OPEN"


@dataclass
class _BreakerSlot:
    state: CircuitState = CircuitState.CLOSED
    consecutive_failures: int = 0
    opened_at: float = 0.0
    half_open_in_flight: bool = False


class CircuitBreaker:
    """3-state per-provider circuit breaker: CLOSED -> OPEN (10m) -> HALF_OPEN."""

    def __init__(
        self,
        *,
        failure_threshold: int = 5,
        open_seconds: float = 600.0,
        clock: Callable[[], float] = time.monotonic,
    ):
        self._threshold = failure_threshold
        self._open_seconds = open_seconds
        self._clock = clock
        self._slots: Dict[str, _BreakerSlot] = {}

    def slot(self, provider: str) -> _BreakerSlot:
        slot = self._slots.get(provider)
        if slot is None:
            slot = _BreakerSlot()
            self._slots[provider] = slot
        return slot

    def state(self, provider: str) -> CircuitState:
        slot = self.slot(provider)
        if slot.state == CircuitState.OPEN:
            if (self._clock() - slot.opened_at) >= self._open_seconds:
                slot.state = CircuitState.HALF_OPEN
                slot.half_open_in_flight = False
        return slot.state

    def allow_request(self, provider: str) -> bool:
        st = self.state(provider)
        slot = self.slot(provider)
        if st == CircuitState.CLOSED:
            return True
        if st == CircuitState.OPEN:
            return False
        # HALF_OPEN: allow a single probe at a time
        if slot.half_open_in_flight:
            return False
        slot.half_open_in_flight = True
        return True

    def record_success(self, provider: str) -> None:
        slot = self.slot(provider)
        slot.state = CircuitState.CLOSED
        slot.consecutive_failures = 0
        slot.opened_at = 0.0
        slot.half_open_in_flight = False

    def record_failure(self, provider: str) -> None:
        slot = self.slot(provider)
        if slot.state == CircuitState.HALF_OPEN:
            slot.state = CircuitState.OPEN
            slot.opened_at = self._clock()
            slot.half_open_in_flight = False
            slot.consecutive_failures = self._threshold
            return
        slot.consecutive_failures += 1
        if slot.consecutive_failures >= self._threshold:
            slot.state = CircuitState.OPEN
            slot.opened_at = self._clock()
            slot.half_open_in_flight = False


class ProviderRateLimiter:
    """Per-provider async min-interval + concurrency limiter."""

    def __init__(
        self,
        *,
        intervals: Optional[Dict[str, float]] = None,
        default_interval: float = 0.25,
        max_concurrent: int = 4,
        clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
    ):
        self._intervals = dict(DEFAULT_PROVIDER_INTERVALS)
        if intervals:
            self._intervals.update(intervals)
        self._default_interval = default_interval
        self._max_concurrent = max_concurrent
        self._clock = clock
        self._sleep = sleep
        self._locks: Dict[str, asyncio.Lock] = {}
        self._semaphores: Dict[str, asyncio.Semaphore] = {}
        self._last_request_at: Dict[str, float] = {}

    def _lock(self, provider: str) -> asyncio.Lock:
        lock = self._locks.get(provider)
        if lock is None:
            lock = asyncio.Lock()
            self._locks[provider] = lock
        return lock

    def _semaphore(self, provider: str) -> asyncio.Semaphore:
        sem = self._semaphores.get(provider)
        if sem is None:
            sem = asyncio.Semaphore(self._max_concurrent)
            self._semaphores[provider] = sem
        return sem

    async def acquire(self, provider: str) -> asyncio.Semaphore:
        sem = self._semaphore(provider)
        await sem.acquire()
        try:
            interval = self._intervals.get(provider, self._default_interval)
            if interval > 0:
                async with self._lock(provider):
                    now = self._clock()
                    last = self._last_request_at.get(provider)
                    if last is not None:
                        wait = interval - (now - last)
                        if wait > 0:
                            await self._sleep(wait)
                    self._last_request_at[provider] = self._clock()
            return sem
        except BaseException:
            sem.release()
            raise


class HttpxClient:
    def __init__(
        self,
        timeout: float = 20.0,
        user_agent: str = BROWSER_UA,
        *,
        circuit_breaker: Optional[CircuitBreaker] = None,
        rate_limiter: Optional[ProviderRateLimiter] = None,
    ):
        self._client = httpx.AsyncClient(
            timeout=timeout, follow_redirects=True, headers={"User-Agent": user_agent}
        )
        self.circuit_breaker = circuit_breaker or CircuitBreaker()
        self.rate_limiter = rate_limiter or ProviderRateLimiter()

    async def aclose(self) -> None:
        await self._client.aclose()

    @staticmethod
    def _is_circuit_failure_status(status: int) -> bool:
        return status == 429 or status >= 500

    async def _request(self, method: str, url: str, **kwargs: Any) -> httpx.Response:
        provider = provider_for_url(url)
        if not self.circuit_breaker.allow_request(provider):
            raise CircuitOpenError(f"{provider} temporarily unavailable (circuit open)")

        sem = await self.rate_limiter.acquire(provider)
        try:
            try:
                resp = await self._client.request(method, url, **kwargs)
            except httpx.TimeoutException as exc:
                self.circuit_breaker.record_failure(provider)
                raise UpstreamError(f"Timed out contacting {httpx.URL(url).host}") from exc
            except httpx.HTTPError as exc:
                self.circuit_breaker.record_failure(provider)
                raise UpstreamError(f"Could not reach {httpx.URL(url).host}") from exc

            if resp.status_code >= 400:
                if self._is_circuit_failure_status(resp.status_code):
                    self.circuit_breaker.record_failure(provider)
                else:
                    # 400/404 are valid upstream answers (e.g. unknown user), not outages.
                    self.circuit_breaker.record_success(provider)
                raise UpstreamHTTPError(resp.status_code, resp.text[:2000])

            return resp
        finally:
            sem.release()

    def _json(self, resp: httpx.Response, url: str) -> Any:
        provider = provider_for_url(url)
        try:
            data = resp.json()
        except ValueError as exc:
            self.circuit_breaker.record_failure(provider)
            raise UpstreamError(f"Invalid JSON from {httpx.URL(url).host}") from exc
        self.circuit_breaker.record_success(provider)
        return data

    async def get_json(self, url: str, *, params: Mapping[str, Any] | None = None,
                       headers: Mapping[str, str] | None = None) -> Any:
        resp = await self._request("GET", url, params=params, headers=headers)
        return self._json(resp, url)

    async def get_text(self, url: str, *, params: Mapping[str, Any] | None = None,
                       headers: Mapping[str, str] | None = None) -> str:
        resp = await self._request("GET", url, params=params, headers=headers)
        self.circuit_breaker.record_success(provider_for_url(url))
        return resp.text

    async def post_json(self, url: str, *, json: Any,
                        headers: Mapping[str, str] | None = None) -> Any:
        resp = await self._request("POST", url, json=json, headers=headers)
        return self._json(resp, url)
