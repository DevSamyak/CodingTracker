"""Redis-backed limits for manual refreshes and coach reports."""

from fastapi import Request

from .cache import UpstashRedisClient
from .errors import RateLimitError


class RedisRateLimiter:
    def __init__(self, redis: UpstashRedisClient | None = None):
        self._redis = redis

    async def enforce(self, key: str, limit: int, window_seconds: int, message: str | None = None) -> None:
        if self._redis is None:
            return
        key = f"quota:{key}"
        results = await self._redis.pipeline([
            ["INCR", key],
            ["EXPIRE", key, window_seconds, "NX"],
        ])
        if results and isinstance(results[0], int) and results[0] > limit:
            raise RateLimitError(message or "Rate limit exceeded.")


def client_identifier(request: Request) -> str:
    forwarded = request.headers.get("x-forwarded-for", "").split(",")[0].strip()
    device_id = request.headers.get("x-device-id", "").strip()
    if device_id:
        return f"dev:{device_id}"
    if forwarded:
        return f"ip:{forwarded}"
    host = request.client.host if request.client else "local"
    return f"ip:{host}"
