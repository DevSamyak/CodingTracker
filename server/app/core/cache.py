"""Single DB-backed TTL cache with stale fallback on upstream failure."""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Awaitable, Callable, Generic, Optional, Tuple, TypeVar

from sqlalchemy import delete, select

from ..db.models import CacheEntry
from ..db.session import Database
from .errors import BadRequestError, NotFoundError

log = logging.getLogger(__name__)
T = TypeVar("T")


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _ensure_utc(dt: datetime) -> datetime:
    return dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt.astimezone(timezone.utc)


@dataclass
class CacheResult(Generic[T]):
    value: T
    stale: bool
    cached_at: datetime


class CacheStore:
    """Stores cached JSON in Postgres/SQLite `cache_entries`."""

    def __init__(
        self,
        db: Database,
        *,
        now_fn: Callable[[], datetime] = _utcnow,
    ):
        self._db = db
        self._now = now_fn

    async def _read(self, key: str) -> Optional[Tuple[str, datetime]]:
        try:
            async with self._db.session() as sess:
                row = (await sess.execute(select(CacheEntry).where(CacheEntry.cache_key == key))).scalar_one_or_none()
            if row is None:
                return None
            return row.payload_json, _ensure_utc(row.last_fetched_at)
        except Exception as exc:
            log.warning("Cache read failed for %s: %r", key, exc)
            return None

    async def _write(self, key: str, payload_json: str, fetched_at: datetime) -> None:
        try:
            async with self._db.session() as sess:
                row = (await sess.execute(select(CacheEntry).where(CacheEntry.cache_key == key))).scalar_one_or_none()
                if row is None:
                    sess.add(CacheEntry(cache_key=key, payload_json=payload_json, last_fetched_at=fetched_at))
                else:
                    row.payload_json = payload_json
                    row.last_fetched_at = fetched_at
                await sess.commit()
        except Exception as exc:
            log.warning("Cache write failed for %s: %r", key, exc)

    async def clear(self) -> None:
        async with self._db.session() as sess:
            await sess.execute(delete(CacheEntry))
            await sess.commit()

    async def get_or_fetch(
        self,
        key: str,
        ttl_seconds: float,
        factory: Callable[[], Awaitable[T]],
        *,
        serialize: Optional[Callable[[T], Any]] = None,
        deserialize: Optional[Callable[[Any], T]] = None,
        force: bool = False,
    ) -> CacheResult[T]:
        now = _ensure_utc(self._now())
        cached = await self._read(key)
        decoded_old: Optional[T] = None

        if cached is not None:
            raw_json, fetched_at = cached
            try:
                parsed = json.loads(raw_json)
                decoded_old = deserialize(parsed) if deserialize else parsed
            except Exception as exc:
                log.warning("Corrupt cache entry ignored for %s: %r", key, exc)
                decoded_old = None

            if decoded_old is not None and not force:
                age = (now - fetched_at).total_seconds()
                if age < ttl_seconds:
                    return CacheResult(value=decoded_old, stale=False, cached_at=fetched_at)

        try:
            fresh = await factory()
        except Exception:
            if decoded_old is not None:
                # Propagate explicit 400/404 user/input errors, but serve old data on upstream failures.
                import sys

                exc = sys.exc_info()[1]
                if not isinstance(exc, (BadRequestError, NotFoundError)):
                    log.warning("Upstream failed for %s; serving stale cached copy: %r", key, exc)
                    return CacheResult(value=decoded_old, stale=True, cached_at=cached[1])  # type: ignore[index]
            raise

        encoded = serialize(fresh) if serialize else fresh
        await self._write(key, json.dumps(encoded), now)
        return CacheResult(value=fresh, stale=False, cached_at=now)
