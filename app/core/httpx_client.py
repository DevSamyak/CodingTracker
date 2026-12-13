"""Shared HTTP transport for read-only provider requests."""

import asyncio
from typing import Any, Mapping

import httpx

from .errors import UpstreamError, UpstreamHTTPError
from .http import BROWSER_UA


class HttpxClient:
    def __init__(self, timeout: float = 10, user_agent: str = BROWSER_UA):
        self._client = httpx.AsyncClient(
            timeout=httpx.Timeout(timeout, connect=5), follow_redirects=True,
            headers={"User-Agent": user_agent},
        )

    async def aclose(self) -> None:
        await self._client.aclose()

    async def _request(self, method: str, url: str, **kwargs: Any) -> httpx.Response:
        for attempt in range(3):
            if attempt:
                await asyncio.sleep(0.25 * 2 ** (attempt - 1))
            try:
                response = await self._client.request(method, url, **kwargs)
            except httpx.TransportError as exc:
                if attempt < 2:
                    continue
                raise UpstreamError(f"Could not reach {httpx.URL(url).host}") from exc
            status = response.status_code
            if status < 400:
                return response
            if attempt == 2 or (status != 429 and status < 500):
                raise UpstreamHTTPError(status, response.text[:2000])

    def _json(self, resp: httpx.Response, url: str) -> Any:
        try:
            return resp.json()
        except ValueError as exc:
            raise UpstreamError(f"Invalid JSON from {httpx.URL(url).host}") from exc

    async def get_json(self, url: str, *, params: Mapping[str, Any] | None = None,
                       headers: Mapping[str, str] | None = None) -> Any:
        resp = await self._request("GET", url, params=params, headers=headers)
        return self._json(resp, url)

    async def get_text(self, url: str, *, params: Mapping[str, Any] | None = None,
                       headers: Mapping[str, str] | None = None) -> str:
        resp = await self._request("GET", url, params=params, headers=headers)
        return resp.text

    async def post_json(self, url: str, *, json: Any,
                        headers: Mapping[str, str] | None = None) -> Any:
        resp = await self._request("POST", url, json=json, headers=headers)
        return self._json(resp, url)
