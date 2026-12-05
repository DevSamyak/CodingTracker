"""Sliding-window rate limiter backed by Upstash Redis REST with in-memory fallback."""

from __future__ import annotations

import asyncio
import time
import uuid
from collections import deque
from dataclasses import dataclass
from typing import Callable, Deque, Dict, Optional

from fastapi import Request

from .cache import UpstashRedisClient
from .errors import RateLimitError


@dataclass
class RateLimitDecision:
    allowed: bool
    remaining: int
    retry_after_seconds: int


class SlidingWindowRateLimiter:
    """Protects expensive endpoints (manual force-refresh, AI coach, etc.)."""

    def __init__(
        self,
        *,
        redis: Optional[UpstashRedisClient] = None,
        clock: Callable[[], float] = time.time,
    ):
        self._redis = redis
        self._clock = clock
        self._windows: Dict[str, Deque[float]] = {}
        self._lock = asyncio.Lock()

    async def check(self, key: str, limit: int, window_seconds: int) -> RateLimitDecision:
        now = self._clock()
        if self._redis is not None:
            decision = await self._check_redis(key, limit, window_seconds, now)
            if decision is not None:
                return decision
        return await self._check_memory(key, limit, window_seconds, now)

    async def enforce(self, key: str, limit: int, window_seconds: int, message: Optional[str] = None) -> None:
        decision = await self.check(key, limit, window_seconds)
        if not decision.allowed:
            raise RateLimitError(
                message or f"Rate limit exceeded. Try again in {decision.retry_after_seconds}s."
            )

    async def _check_redis(
        self, key: str, limit: int, window_seconds: int, now: float
    ) -> Optional[RateLimitDecision]:
        assert self._redis is not None
        rkey = f"rl:{key}"
        cutoff = now - window_seconds
        member = f"{now}:{uuid.uuid4().hex[:8]}"
        results = await self._redis.pipeline([
            ["ZREMRANGEBYSCORE", rkey, "-inf", cutoff],
            ["ZCARD", rkey],
            ["ZADD", rkey, now, member],
            ["EXPIRE", rkey, max(1, int(window_seconds))],
        ])
        if len(results) < 2 or results[1] is None:
            return None
        try:
            prior_count = int(results[1])
        except (TypeError, ValueError):
            return None

        if prior_count >= limit:
            # Remove the speculative member so blocked attempts do not consume quota.
            await self._redis.pipeline([["ZREM", rkey, member]])
            return RateLimitDecision(allowed=False, remaining=0, retry_after_seconds=max(1, int(window_seconds)))
        return RateLimitDecision(
            allowed=True,
            remaining=max(0, limit - prior_count - 1),
            retry_after_seconds=0,
        )

    async def _check_memory(
        self, key: str, limit: int, window_seconds: int, now: float
    ) -> RateLimitDecision:
        async with self._lock:
            q = self._windows.setdefault(key, deque())
            cutoff = now - window_seconds
            while q and q[0] <= cutoff:
                q.popleft()
            if len(q) >= limit:
                retry_after = max(1, int(q[0] + window_seconds - now) + 1)
                return RateLimitDecision(allowed=False, remaining=0, retry_after_seconds=retry_after)
            q.append(now)
            return RateLimitDecision(
                allowed=True,
                remaining=max(0, limit - len(q)),
                retry_after_seconds=0,
            )


def client_identifier(request: Request) -> str:
    forwarded = request.headers.get("x-forwarded-for", "").split(",")[0].strip()
    device_id = request.headers.get("x-device-id", "").strip()
    if device_id:
        return f"dev:{device_id}"
    if forwarded:
        return f"ip:{forwarded}"
    host = request.client.host if request.client else "local"
    return f"ip:{host}"
