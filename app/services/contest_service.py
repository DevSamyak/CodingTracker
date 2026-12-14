from __future__ import annotations

import asyncio
import logging
from datetime import datetime
from typing import Callable, Dict, Iterable, List, Optional

from ..core.cache import CacheResult, CacheStore
from ..core.errors import AppError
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
        cache: CacheStore,
        ttl: float = 900,
        *,
        now_fn: Callable[[], datetime] = utcnow,
    ):
        self._providers = providers
        self._cache = cache
        self._ttl = ttl
        self._now_fn = now_fn

    async def _fetch_platform(self, pid: str, *, force: bool = False) -> CacheResult[List[Contest]]:
        return await self._cache.get_or_fetch(
            f"contests:{pid}",
            self._ttl,
            self._providers[pid].upcoming_contests,
            serialize=_serialize_contests,
            deserialize=_deserialize_contests,
            force=force,
        )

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
            if isinstance(res, BaseException):
                log.warning("contest fetch failed for %s: %r", pid, res)
                degraded_providers.append(pid)
                msg = res.message if isinstance(res, AppError) else "Could not load contests"
                warnings.append(ProviderWarning(platform_id=pid, message=msg))  # type: ignore[arg-type]
                continue

            rows = res.value
            if res.stale:
                any_stale = True
                degraded_providers.append(pid)
                warnings.append(ProviderWarning(platform_id=pid, message="Using cached contests (upstream delayed)"))  # type: ignore[arg-type]
            sync_dt = res.cached_at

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
