"""httpx-backed HttpClient with tenacity retries and a Codeforces politeness delay."""

from __future__ import annotations

import asyncio
import time
from typing import Any, Awaitable, Callable, Mapping, Optional

import httpx
from tenacity import AsyncRetrying, retry_if_exception_type, stop_after_attempt, wait_exponential

from .errors import UpstreamError, UpstreamHTTPError
from .http import BROWSER_UA

CODEFORCES_MIN_INTERVAL = 2.0


class _RetryableHTTPError(Exception):
    """Internal wrapper so tenacity retries 429/5xx while 404/4xx fail immediately."""

    def __init__(self, status: int, body: str):
        super().__init__(f"upstream HTTP {status}")
        self.status = status
        self.body = body


def _is_codeforces_url(url: str) -> bool:
    host = (httpx.URL(url).host or "").lower()
    return "codeforces.com" in host


class HttpxClient:
    def __init__(
        self,
        timeout: float = 20.0,
        user_agent: str = BROWSER_UA,
        *,
        codeforces_interval: float = CODEFORCES_MIN_INTERVAL,
        clock: Callable[[], float] = time.monotonic,
        sleep: Callable[[float], Awaitable[None]] = asyncio.sleep,
        retry_sleep: Optional[Callable[[float], Awaitable[None]]] = None,
    ):
        self._client = httpx.AsyncClient(
            timeout=timeout, follow_redirects=True, headers={"User-Agent": user_agent}
        )
        self._cf_interval = codeforces_interval
        self._clock = clock
        self._sleep = sleep
        self._retry_sleep = retry_sleep or sleep
        self._cf_lock = asyncio.Lock()
        self._last_cf_at: Optional[float] = None

    async def aclose(self) -> None:
        await self._client.aclose()

    async def _wait_for_codeforces(self) -> None:
        if self._cf_interval <= 0:
            return
        async with self._cf_lock:
            now = self._clock()
            if self._last_cf_at is not None:
                wait = self._cf_interval - (now - self._last_cf_at)
                if wait > 0:
                    await self._sleep(wait)
            self._last_cf_at = self._clock()

    async def _send_once(self, method: str, url: str, **kwargs: Any) -> httpx.Response:
        if _is_codeforces_url(url):
            await self._wait_for_codeforces()
        resp = await self._client.request(method, url, **kwargs)
        if resp.status_code == 429 or resp.status_code >= 500:
            raise _RetryableHTTPError(resp.status_code, resp.text[:2000])
        if resp.status_code >= 400:
            raise UpstreamHTTPError(resp.status_code, resp.text[:2000])
        return resp

    async def _request(self, method: str, url: str, **kwargs: Any) -> httpx.Response:
        host = httpx.URL(url).host
        try:
            async for attempt in AsyncRetrying(
                stop=stop_after_attempt(3),
                wait=wait_exponential(multiplier=0.5, min=0.5, max=4.0),
                retry=retry_if_exception_type((httpx.HTTPError, _RetryableHTTPError)),
                sleep=self._retry_sleep,
                reraise=True,
            ):
                with attempt:
                    return await self._send_once(method, url, **kwargs)
        except _RetryableHTTPError as exc:
            raise UpstreamHTTPError(exc.status, exc.body) from exc
        except httpx.TimeoutException as exc:
            raise UpstreamError(f"Timed out contacting {host}") from exc
        except httpx.HTTPError as exc:
            raise UpstreamError(f"Could not reach {host}") from exc
        raise AssertionError("unreachable")

    def _json(self, resp: httpx.Response, url: str) -> Any:
        try:
            return resp.json()
        except ValueError as exc:
            raise UpstreamError(f"Invalid JSON from {httpx.URL(url).host}") from exc

    async def get_json(
        self,
        url: str,
        *,
        params: Mapping[str, Any] | None = None,
        headers: Mapping[str, str] | None = None,
    ) -> Any:
        resp = await self._request("GET", url, params=params, headers=headers)
        return self._json(resp, url)

    async def get_text(
        self,
        url: str,
        *,
        params: Mapping[str, Any] | None = None,
        headers: Mapping[str, str] | None = None,
    ) -> str:
        resp = await self._request("GET", url, params=params, headers=headers)
        return resp.text

    async def post_json(
        self,
        url: str,
        *,
        json: Any,
        headers: Mapping[str, str] | None = None,
    ) -> Any:
        resp = await self._request("POST", url, json=json, headers=headers)
        return self._json(resp, url)
