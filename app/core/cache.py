"""Two-tier async cache (L1 in-memory LRU + L2 Upstash Redis REST) with singleflight and SWR.

- L1: in-memory TTL LRU cache (default 60s when backed by L2, or up to hard_ttl in L1-only mode).
- L2: optional Upstash Redis REST backend over async httpx (falls back cleanly to L1-only if unset).
- Singleflight: per-key asyncio.Lock + inflight future deduplication so N concurrent callers trigger 1 fetch.
- SWR: soft TTL triggers non-blocking background refresh via asyncio.create_task; hard TTL bounds staleness.
- Failures are never cached.
"""

from __future__ import annotations

import asyncio
import json
import logging
import time
from collections import OrderedDict
from dataclasses import dataclass
from typing import Any, Awaitable, Callable, Dict, Generic, Optional, Protocol, TypeVar

import httpx

log = logging.getLogger(__name__)

T = TypeVar("T")


def normalize_cache_key(key: str) -> str:
    return ":".join(part.strip().lower() for part in key.split(":"))


class RedisRestBackend(Protocol):
    async def get(self, key: str) -> Optional[str]: ...
    async def set(self, key: str, value: str, ex_seconds: int) -> None: ...
    async def delete(self, key: str) -> None: ...
    async def aclose(self) -> None: ...


class UpstashRedisClient:
    """Async REST client for Upstash Redis (zero blocking calls)."""

    def __init__(self, url: str, token: str, timeout: float = 5.0):
        self._base_url = url.rstrip("/")
        self._headers = {"Authorization": f"Bearer {token}"}
        self._client = httpx.AsyncClient(timeout=timeout, headers=self._headers)

    async def get(self, key: str) -> Optional[str]:
        try:
            resp = await self._client.post(f"{self._base_url}", json=["GET", key])
            if resp.status_code >= 400:
                return None
            data = resp.json()
            res = data.get("result")
            return res if isinstance(res, str) else None
        except Exception as exc:
            log.warning("Upstash Redis GET failed for %s: %r", key, exc)
            return None

    async def set(self, key: str, value: str, ex_seconds: int) -> None:
        try:
            ttl = max(1, int(ex_seconds))
            await self._client.post(f"{self._base_url}", json=["SET", key, value, "EX", ttl])
        except Exception as exc:
            log.warning("Upstash Redis SET failed for %s: %r", key, exc)

    async def delete(self, key: str) -> None:
        try:
            await self._client.post(f"{self._base_url}", json=["DEL", key])
        except Exception as exc:
            log.warning("Upstash Redis DEL failed for %s: %r", key, exc)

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


@dataclass
class _CacheEntry(Generic[T]):
    value: T
    stored_at: float
    l1_expires_at: float
    hard_expires_at: float


@dataclass
class CacheResult(Generic[T]):
    value: T
    stale: bool
    cached_at: float


class CacheManager:
    """Two-tier L1/L2 cache with singleflight deduplication and Stale-While-Revalidate."""

    def __init__(
        self,
        *,
        l2: Optional[RedisRestBackend] = None,
        clock: Callable[[], float] = time.time,
        l1_ttl: float = 60.0,
        max_entries: int = 2048,
    ):
        self._l2 = l2
        self._clock = clock
        self._l1_ttl = l1_ttl
        self._max = max_entries
        self._l1: OrderedDict[str, _CacheEntry[Any]] = OrderedDict()
        self._locks: Dict[str, asyncio.Lock] = {}
        self._inflight: Dict[str, "asyncio.Future[Any]"] = {}
        self._bg_tasks: Dict[str, "asyncio.Task[Any]"] = {}

    @property
    def has_l2(self) -> bool:
        return self._l2 is not None

    def _get_lock(self, norm_key: str) -> asyncio.Lock:
        lock = self._locks.get(norm_key)
        if lock is None:
            lock = asyncio.Lock()
            self._locks[norm_key] = lock
        return lock

    def _l1_get(self, norm_key: str, *, allow_l1_expired: bool = False) -> Optional[_CacheEntry[Any]]:
        entry = self._l1.get(norm_key)
        if entry is None:
            return None
        now = self._clock()
        if entry.hard_expires_at <= now:
            del self._l1[norm_key]
            return None
        if not allow_l1_expired and self._l2 is not None and entry.l1_expires_at <= now:
            del self._l1[norm_key]
            return None
        self._l1.move_to_end(norm_key)
        return entry

    def _l1_put(self, norm_key: str, value: Any, stored_at: float, hard_ttl: float) -> _CacheEntry[Any]:
        now = self._clock()
        l1_exp = (now + min(self._l1_ttl, hard_ttl)) if self._l2 is not None else (stored_at + hard_ttl)
        entry = _CacheEntry(
            value=value,
            stored_at=stored_at,
            l1_expires_at=l1_exp,
            hard_expires_at=stored_at + hard_ttl,
        )
        if norm_key in self._l1:
            self._l1.move_to_end(norm_key)
        self._l1[norm_key] = entry
        while len(self._l1) > self._max:
            self._l1.popitem(last=False)
        return entry

    async def _l2_get(
        self,
        norm_key: str,
        hard_ttl: float,
        deserializer: Optional[Callable[[Any], T]],
    ) -> Optional[_CacheEntry[T]]:
        if self._l2 is None:
            return None
        raw = await self._l2.get(norm_key)
        if not raw:
            return None
        try:
            envelope = json.loads(raw)
            stored_at = float(envelope["stored_at"])
            payload = envelope["data"]
            value: Any = deserializer(payload) if deserializer else payload
            now = self._clock()
            if stored_at + hard_ttl <= now:
                return None
            return self._l1_put(norm_key, value, stored_at, hard_ttl)
        except Exception as exc:
            log.warning("Failed decoding L2 cache entry for %s: %r", norm_key, exc)
            return None

    async def _l2_put(
        self,
        norm_key: str,
        value: Any,
        stored_at: float,
        hard_ttl: float,
        serializer: Optional[Callable[[Any], Any]],
    ) -> None:
        if self._l2 is None:
            return
        try:
            payload = serializer(value) if serializer else value
            encoded = json.dumps({"stored_at": stored_at, "data": payload})
            await self._l2.set(norm_key, encoded, int(max(1.0, hard_ttl)))
        except Exception as exc:
            log.warning("Failed encoding L2 cache entry for %s: %r", norm_key, exc)

    async def _singleflight(
        self,
        norm_key: str,
        hard_ttl: float,
        factory: Callable[[], Awaitable[T]],
        *,
        serializer: Optional[Callable[[T], Any]] = None,
        deserializer: Optional[Callable[[Any], T]] = None,
        force: bool = False,
    ) -> CacheResult[T]:
        # Coalesce callers that arrive while an upstream fetch is already in flight.
        pending = self._inflight.get(norm_key)
        if pending is not None:
            val = await asyncio.shield(pending)
            entry = self._l1_get(norm_key, allow_l1_expired=True)
            cached_at = entry.stored_at if entry else self._clock()
            return CacheResult(value=val, stale=False, cached_at=cached_at)

        lock = self._get_lock(norm_key)
        async with lock:
            if not force:
                entry = self._l1_get(norm_key)
                if entry is None:
                    entry = await self._l2_get(norm_key, hard_ttl, deserializer)
                if entry is not None:
                    return CacheResult(value=entry.value, stale=False, cached_at=entry.stored_at)

            # Re-check inflight inside lock
            pending = self._inflight.get(norm_key)
            if pending is not None:
                val = await asyncio.shield(pending)
                entry = self._l1_get(norm_key, allow_l1_expired=True)
                return CacheResult(value=val, stale=False, cached_at=entry.stored_at if entry else self._clock())

            future: "asyncio.Future[T]" = asyncio.get_running_loop().create_future()
            self._inflight[norm_key] = future
            try:
                value = await factory()
            except BaseException as exc:
                future.set_exception(exc)
                future.exception()
                raise
            else:
                now = self._clock()
                self._l1_put(norm_key, value, now, hard_ttl)
                await self._l2_put(norm_key, value, now, hard_ttl, serializer)
                future.set_result(value)
                return CacheResult(value=value, stale=False, cached_at=now)
            finally:
                self._inflight.pop(norm_key, None)

    def _schedule_refresh(
        self,
        norm_key: str,
        hard_ttl: float,
        factory: Callable[[], Awaitable[T]],
        serializer: Optional[Callable[[T], Any]],
    ) -> None:
        existing = self._bg_tasks.get(norm_key)
        if existing is not None and not existing.done():
            return

        async def _runner() -> None:
            try:
                await self._singleflight(
                    norm_key,
                    hard_ttl,
                    factory,
                    serializer=serializer,
                    force=True,
                )
            except Exception as exc:
                log.warning("Background SWR refresh failed for %s: %r", norm_key, exc)
            finally:
                self._bg_tasks.pop(norm_key, None)

        task = asyncio.create_task(_runner())
        self._bg_tasks[norm_key] = task

    async def get_swr(
        self,
        key: str,
        *,
        soft_ttl: float,
        hard_ttl: float,
        factory: Callable[[], Awaitable[T]],
        serializer: Optional[Callable[[T], Any]] = None,
        deserializer: Optional[Callable[[Any], T]] = None,
        dynamic_soft_ttl: Optional[Callable[[T], float]] = None,
        force: bool = False,
    ) -> CacheResult[T]:
        norm_key = normalize_cache_key(key)
        if not force:
            entry = self._l1_get(norm_key)
            if entry is None:
                entry = await self._l2_get(norm_key, hard_ttl, deserializer)
            if entry is not None:
                eff_soft = dynamic_soft_ttl(entry.value) if dynamic_soft_ttl else soft_ttl
                age = self._clock() - entry.stored_at
                if age <= eff_soft:
                    return CacheResult(value=entry.value, stale=False, cached_at=entry.stored_at)
                if age <= hard_ttl:
                    self._schedule_refresh(norm_key, hard_ttl, factory, serializer)
                    return CacheResult(value=entry.value, stale=True, cached_at=entry.stored_at)

        return await self._singleflight(
            norm_key,
            hard_ttl,
            factory,
            serializer=serializer,
            deserializer=deserializer,
            force=force,
        )

    async def get_stale(
        self,
        key: str,
        *,
        hard_ttl: float,
        deserializer: Optional[Callable[[Any], T]] = None,
    ) -> Optional[CacheResult[T]]:
        """Best-effort cached value up to hard_ttl (used as fallback when upstream fails)."""
        norm_key = normalize_cache_key(key)
        entry = self._l1_get(norm_key, allow_l1_expired=True)
        if entry is None:
            entry = await self._l2_get(norm_key, hard_ttl, deserializer)
        if entry is None:
            return None
        return CacheResult(value=entry.value, stale=True, cached_at=entry.stored_at)

    async def get_value(self, key: str, *, ttl: float = 86400) -> Optional[Any]:
        """Read a JSON-serializable helper value from L1/L2 cache."""
        norm_key = normalize_cache_key(key)
        entry = self._l1_get(norm_key)
        if entry is None:
            entry = await self._l2_get(norm_key, ttl, None)
        return entry.value if entry is not None else None

    async def set_value(self, key: str, value: Any, *, ttl: float = 86400) -> None:
        """Write a JSON-serializable helper value to L1/L2 cache."""
        norm_key = normalize_cache_key(key)
        now = self._clock()
        self._l1_put(norm_key, value, now, ttl)
        await self._l2_put(norm_key, value, now, ttl, None)

    async def get_or_set(
        self,
        key: str,
        ttl: float,
        factory: Callable[[], Awaitable[T]],
        *,
        serializer: Optional[Callable[[T], Any]] = None,
        deserializer: Optional[Callable[[Any], T]] = None,
    ) -> T:
        res = await self.get_swr(
            key,
            soft_ttl=ttl,
            hard_ttl=ttl,
            factory=factory,
            serializer=serializer,
            deserializer=deserializer,
        )
        return res.value

    async def invalidate(self, key: str) -> None:
        norm_key = normalize_cache_key(key)
        self._l1.pop(norm_key, None)
        if self._l2 is not None:
            await self._l2.delete(norm_key)

    async def aclose(self) -> None:
        for task in list(self._bg_tasks.values()):
            task.cancel()
        self._bg_tasks.clear()
        if self._l2 is not None:
            await self._l2.aclose()

    def clear(self) -> None:
        self._l1.clear()


class AsyncTTLCache(CacheManager, Generic[T]):
    """Backward-compatible alias/wrapper around CacheManager."""

    def __init__(self, clock: Callable[[], float] = time.monotonic, max_entries: int = 2048):
        super().__init__(clock=clock, l1_ttl=60.0, max_entries=max_entries)
