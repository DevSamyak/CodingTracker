import json
import logging
from typing import Any, Optional, Protocol

import httpx

log = logging.getLogger(__name__)


class RedisRestBackend(Protocol):
    async def get(self, key: str) -> Optional[str]: ...
    async def set(self, key: str, value: str, ex_seconds: int) -> None: ...
    async def delete(self, key: str) -> None: ...
    async def aclose(self) -> None: ...


class UpstashRedisClient:
    """Async REST client for Upstash Redis (zero blocking calls)."""

    def __init__(self, url: str, token: str, timeout: float = 5.0):
        self._base_url = url.rstrip("/")
        self._client = httpx.AsyncClient(timeout=timeout, headers={"Authorization": f"Bearer {token}"})

    async def _command(self, *args: Any) -> Any:
        response = await self._client.post(self._base_url, json=args)
        response.raise_for_status()
        return response.json().get("result")

    async def get(self, key: str) -> Optional[str]:
        return await self._command("GET", key)

    async def set(self, key: str, value: str, ex_seconds: int) -> None:
        await self._command("SET", key, value, "EX", ex_seconds)

    async def delete(self, key: str) -> None:
        await self._command("DEL", key)

    async def pipeline(self, commands: list[list[Any]]) -> list[Any]:
        try:
            resp = await self._client.post(f"{self._base_url}/pipeline", json=commands)
            if resp.status_code >= 400:
                return []
            data = resp.json()
            if isinstance(data, list):
                return [item.get("result") if isinstance(item, dict) else item for item in data]
        except Exception as exc:
            log.warning("Upstash Redis pipeline failed: %r", exc)
        return []

    async def aclose(self) -> None:
        await self._client.aclose()


class CacheManager:
    def __init__(self, redis: RedisRestBackend | None = None):
        self.redis = redis

    async def get(self, key: str) -> Any:
        if self.redis:
            try:
                raw = await self.redis.get("v2:" + key)
                if raw is not None:
                    return json.loads(raw)
            except (httpx.HTTPError, OSError, ValueError):
                log.warning("Redis read failed")
        return None

    async def set(self, key: str, value: Any, ttl_seconds: float) -> None:
        if self.redis and ttl_seconds > 0:
            try:
                await self.redis.set("v2:" + key, json.dumps(value), max(1, int(ttl_seconds)))
            except (httpx.HTTPError, OSError, ValueError):
                log.warning("Redis write failed")

    async def delete(self, key: str) -> None:
        if self.redis:
            try:
                await self.redis.delete("v2:" + key)
            except (httpx.HTTPError, OSError, ValueError):
                log.warning("Redis delete failed")

    async def aclose(self) -> None:
        if self.redis:
            await self.redis.aclose()
