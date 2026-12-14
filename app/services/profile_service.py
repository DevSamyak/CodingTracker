from __future__ import annotations

import asyncio
import logging
from datetime import datetime, timezone
from typing import Dict, List, Optional

from ..core.cache import CacheStore
from ..core.errors import AppError, BadRequestError
from ..providers.base import PlatformProvider, utcnow, validate_handle
from ..schemas.models import (
    BatchItem,
    BatchResponse,
    BatchResult,
    ContestResult,
    RatingPoint,
    UnifiedProfile,
)

log = logging.getLogger(__name__)


def _serialize_profile(p: UnifiedProfile) -> dict:
    return p.model_dump(mode="json")


def _deserialize_profile(data: dict) -> UnifiedProfile:
    return UnifiedProfile.model_validate(data)


def _serialize_results(rows: List[ContestResult]) -> list:
    return [r.model_dump(mode="json") for r in rows]


def _deserialize_results(data: list) -> List[ContestResult]:
    return [ContestResult.model_validate(item) for item in data]


class ProfileService:
    def __init__(
        self,
        providers: Dict[str, PlatformProvider],
        cache: CacheStore,
        profile_ttl: float = 1800,
        history_ttl: float = 600,
    ):
        self._providers = providers
        self._cache = cache
        self._profile_ttl = profile_ttl
        self._history_ttl = history_ttl

    def _provider(self, platform: str) -> PlatformProvider:
        try:
            return self._providers[platform]
        except KeyError:
            raise BadRequestError(f"Unsupported platform: {platform}")

    async def profile(self, platform: str, handle: str, *, force: bool = False) -> UnifiedProfile:
        handle = validate_handle(handle)
        provider = self._provider(platform)
        key = f"profile:{platform}:{handle}"

        async def fetch() -> UnifiedProfile:
            p = await provider.profile(handle)
            if p.synced_at is None:
                p = p.model_copy(update={"synced_at": p.last_updated})
            return p

        res = await self._cache.get_or_fetch(
            key,
            self._profile_ttl,
            fetch,
            serialize=_serialize_profile,
            deserialize=_deserialize_profile,
            force=force,
        )
        if res.stale:
            return res.value.model_copy(
                update={
                    "is_stale": True,
                    "stale": True,
                    "synced_at": res.value.synced_at or res.value.last_updated,
                    "degraded_providers": [platform],
                }
            )
        return res.value

    async def batch(self, items: List[BatchItem], *, force: bool = False) -> List[BatchResult]:
        async def one(item: BatchItem) -> BatchResult:
            try:
                profile = await self.profile(item.platform_id, item.handle, force=force)
                return BatchResult(platform_id=item.platform_id, handle=item.handle, profile=profile)
            except AppError as exc:
                message = exc.message if exc.status_code < 500 else "Profile temporarily unavailable"
                return BatchResult(platform_id=item.platform_id, handle=item.handle, error=message)
            except Exception:  # never let one bad item sink the whole batch
                return BatchResult(platform_id=item.platform_id, handle=item.handle, error="Unexpected error")

        return list(await asyncio.gather(*(one(i) for i in items)))

    async def batch_response(self, items: List[BatchItem], *, force: bool = False) -> BatchResponse:
        results = await self.batch(items, force=force)
        degraded: List[str] = []
        seen_degraded = set()
        any_stale = False
        latest_sync: Optional[datetime] = None

        for r in results:
            if r.error is not None:
                if r.platform_id not in seen_degraded:
                    seen_degraded.add(r.platform_id)
                    degraded.append(r.platform_id)
                continue
            if r.profile is not None:
                if r.profile.stale or r.profile.is_stale:
                    any_stale = True
                for dp in r.profile.degraded_providers:
                    if dp not in seen_degraded:
                        seen_degraded.add(dp)
                        degraded.append(dp)
                sync_ts = r.profile.synced_at or r.profile.last_updated
                if sync_ts.tzinfo is None:
                    sync_ts = sync_ts.replace(tzinfo=timezone.utc)
                if latest_sync is None or sync_ts > latest_sync:
                    latest_sync = sync_ts

        return BatchResponse(
            results=results,
            degraded_providers=degraded,
            stale=any_stale,
            synced_at=latest_sync or utcnow(),
        )

    async def _results(self, platform: str, handle: str) -> List[ContestResult]:
        handle = validate_handle(handle)
        provider = self._provider(platform)
        res = await self._cache.get_or_fetch(
            f"results:{platform}:{handle}",
            self._history_ttl,
            lambda: provider.contest_results(handle),
            serialize=_serialize_results,
            deserialize=_deserialize_results,
        )
        return res.value

    async def rating_history(self, platform: str, handle: str) -> List[RatingPoint]:
        return [
            RatingPoint(date=r.date, rating=r.new_rating, label=r.event)
            for r in await self._results(platform, handle)
            if r.date is not None and r.new_rating is not None
        ]

    async def contest_history(self, platform: str, handle: str, limit: int) -> List[ContestResult]:
        """Newest first, like Krono's 'Recent activity' list."""
        return list(reversed(await self._results(platform, handle)))[:limit]

    async def activity(self, platform: str, handle: str, tz_offset_minutes: int, limit: int) -> Dict[str, int]:
        handle = validate_handle(handle)
        provider = self._provider(platform)
        res = await self._cache.get_or_fetch(
            f"activity:v2:{platform}:{handle}:{tz_offset_minutes}:{limit}",
            self._history_ttl,
            lambda: provider.activity(handle, tz_offset_minutes, limit),
        )
        return res.value
