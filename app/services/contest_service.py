from __future__ import annotations

import asyncio
import logging
from datetime import datetime, timezone
from typing import Callable, Dict, Iterable, List, Optional

from ..core.cache import CacheManager, CacheResult
from ..core.errors import AppError
from ..db.repositories import ContestCacheRepository
from ..providers.base import PlatformProvider, phase_for, utcnow
from ..schemas.models import Contest, ContestsResponse, ProviderWarning
from .registry import CONTEST_PLATFORMS

log = logging.getLogger(__name__)


def _blocked(name: str) -> bool:
    n = name.lower()
    return "forecast" in n or "job" in n  # Krono's global filter


def _serialize_contests(contests: List[Contest]) -> list:
    return [c.model_dump(mode="json") for c in contests]


def _deserialize_contests(data: list) -> List[Contest]:
    return [Contest.model_validate(item) for item in data]


class ContestService:
    def __init__(
        self,
        providers: Dict[str, PlatformProvider],
        cache: CacheManager,
        ttl: float = 900,
        *,
        hard_ttl: float = 21600,
        near_soft_ttl: float = 300,
        repo: Optional[ContestCacheRepository] = None,
        now_fn: Callable[[], datetime] = utcnow,
    ):
        self._providers = providers
        self._cache = cache
        self._ttl = ttl
        self._hard_ttl = max(ttl, hard_ttl)
        self._near_soft_ttl = near_soft_ttl
        self._repo = repo
        self._now_fn = now_fn

    def _dynamic_soft_ttl(self, contests: List[Contest]) -> float:
        """Tighten soft TTL to 5m when any upcoming contest starts within 60 minutes."""
        now = self._now_fn()
        for c in contests:
            start = c.start_time if c.start_time.tzinfo else c.start_time.replace(tzinfo=timezone.utc)
            delta = (start - now).total_seconds()
            if 0 <= delta <= 3600:
                return min(self._ttl, self._near_soft_ttl)
        return self._ttl

    async def _fetch_platform(self, pid: str, *, force: bool = False) -> CacheResult[List[Contest]]:
        key = f"contests:{pid}"

        async def fetch() -> List[Contest]:
            rows = await self._providers[pid].upcoming_contests()
            if self._repo is not None:
                try:
                    delays = await self._repo.upsert_many(rows, synced_at=self._now_fn())
                    if delays:
                        existing = await self._cache.get_value(f"contests:delays:{pid}", ttl=3600)
                        merged = list(existing) if isinstance(existing, list) else []
                        for d in delays:
                            merged.append(
                                {
                                    "contest": d.contest.model_dump(mode="json"),
                                    "previous_start": d.previous_start.isoformat(),
                                    "new_start": d.new_start.isoformat(),
                                }
                            )
                        await self._cache.set_value(f"contests:delays:{pid}", merged, ttl=3600)
                except Exception as exc:
                    log.warning("Failed persisting contests_cache for %s: %r", pid, exc)
            return rows

        try:
            return await self._cache.get_swr(
                key,
                soft_ttl=self._ttl,
                hard_ttl=self._hard_ttl,
                factory=fetch,
                serializer=_serialize_contests,
                deserializer=_deserialize_contests,
                dynamic_soft_ttl=self._dynamic_soft_ttl,
                force=force,
            )
        except Exception as exc:
            stale = await self._cache.get_stale(
                key,
                hard_ttl=self._hard_ttl,
                deserializer=_deserialize_contests,
            )
            if stale is not None:
                raise _StaleFallbackError(exc, stale.value, stale.cached_at)
            if self._repo is not None:
                try:
                    db_rows, synced_at = await self._repo.get_active_for_platform(pid, self._now_fn())
                    if db_rows:
                        ts = synced_at.timestamp() if synced_at else self._now_fn().timestamp()
                        raise _StaleFallbackError(exc, db_rows, ts)
                except _StaleFallbackError:
                    raise
                except Exception as db_exc:
                    log.warning("DB fallback read failed for %s: %r", pid, db_exc)
            raise

    async def upcoming(
        self,
        platforms: Optional[Iterable[str]] = None,
        *,
        force: bool = False,
    ) -> ContestsResponse:
        wanted: List[str] = [p for p in (platforms or CONTEST_PLATFORMS) if p in CONTEST_PLATFORMS]
        results = await asyncio.gather(*(self._fetch_platform(p, force=force) for p in wanted), return_exceptions=True)

        contests: List[Contest] = []
        warnings: List[ProviderWarning] = []
        degraded_providers: List[str] = []
        any_stale = False
        now = self._now_fn()
        latest_sync: Optional[datetime] = None

        for pid, res in zip(wanted, results):
            if isinstance(res, _StaleFallbackError):
                log.warning("Serving stale contests fallback for %s: %r", pid, res.cause)
                any_stale = True
                degraded_providers.append(pid)
                msg = res.cause.message if isinstance(res.cause, AppError) else "Using cached contests (upstream delayed)"
                warnings.append(ProviderWarning(platform_id=pid, message=msg))  # type: ignore[arg-type]
                rows = res.rows
                sync_dt = datetime.fromtimestamp(res.cached_at, tz=timezone.utc)
            elif isinstance(res, BaseException):
                log.warning("contest fetch failed for %s: %r", pid, res)
                degraded_providers.append(pid)
                msg = res.message if isinstance(res, AppError) else "Could not load contests"
                warnings.append(ProviderWarning(platform_id=pid, message=msg))  # type: ignore[arg-type]
                continue
            else:
                rows = res.value
                if res.stale:
                    any_stale = True
                sync_dt = datetime.fromtimestamp(res.cached_at, tz=timezone.utc)

            if latest_sync is None or sync_dt > latest_sync:
                latest_sync = sync_dt

            for c in rows:
                phase = phase_for(c.start_time, c.end_time, now)  # cached rows go stale
                if phase == "finished" or _blocked(c.name):
                    continue
                contests.append(c.model_copy(update={"phase": phase}))

        contests.sort(key=lambda c: c.start_time)
        return ContestsResponse(
            contests=contests,
            warnings=warnings,
            fetched_at=now,
            degraded_providers=degraded_providers,
            stale=any_stale,
            synced_at=latest_sync or now,
        )


class _StaleFallbackError(Exception):
    def __init__(self, cause: BaseException, rows: List[Contest], cached_at: float):
        super().__init__(str(cause))
        self.cause = cause
        self.rows = rows
        self.cached_at = cached_at
