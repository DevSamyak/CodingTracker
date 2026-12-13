from __future__ import annotations

import asyncio
from datetime import datetime, timezone
from typing import Dict, List, Optional

from ..db.repositories import load_profile, save_profile
from ..db.session import Database
from ..core.cache import CacheManager
from ..core.errors import AppError, BadRequestError, NotFoundError
from ..providers.base import PlatformProvider, utcnow, validate_handle
from ..schemas.models import (
    BatchItem,
    BatchResponse,
    BatchResult,
    ContestResult,
    RatingPoint,
    UnifiedProfile,
)


class ProfileService:
    def __init__(
        self,
        providers: Dict[str, PlatformProvider],
        cache: CacheManager,
        profile_ttl: float = 1800,
        history_ttl: float = 600,
        *,
        profile_hard_ttl: float = 86400,
        db: Database | None = None,
    ):
        self._providers = providers
        self._cache = cache
        self._profile_ttl = profile_ttl
        self._profile_hard_ttl = max(profile_ttl, profile_hard_ttl)
        self._history_ttl = history_ttl
        self._db = db

    def _provider(self, platform: str) -> PlatformProvider:
        try:
            return self._providers[platform]
        except KeyError:
            raise BadRequestError(f"Unsupported platform: {platform}")

    async def profile(self, platform: str, handle: str, *, force: bool = False) -> UnifiedProfile:
        handle = validate_handle(handle)
        provider = self._provider(platform)
        key = f"profile:{platform}:{handle}"

        cached = None if force else await self._cache.get(key)
        if cached is not None:
            return UnifiedProfile.model_validate(cached)
        try:
            profile = await provider.profile(handle)
        except (BadRequestError, NotFoundError):
            raise
        except Exception:
            if self._db:
                fallback = await load_profile(self._db, key, self._profile_hard_ttl)
                if fallback:
                    return fallback.model_copy(update={"is_stale": True, "stale": True, "degraded_providers": [platform]})
            raise
        if profile.synced_at is None:
            profile = profile.model_copy(update={"synced_at": profile.last_updated})
        await self._cache.set(key, profile.model_dump(mode="json"), self._profile_ttl)
        if self._db:
            await save_profile(self._db, key, profile)
        return profile

    async def batch(self, items: List[BatchItem], *, force: bool = False) -> List[BatchResult]:
        async def one(item: BatchItem) -> BatchResult:
            try:
                profile = await self.profile(item.platform_id, item.handle, force=force)
                return BatchResult(platform_id=item.platform_id, handle=item.handle, profile=profile)
            except AppError as exc:
                return BatchResult(platform_id=item.platform_id, handle=item.handle, error=exc.message)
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
        key = f"results:v2:{platform}:{handle}"
        cached = await self._cache.get(key)
        if cached is not None:
            return [ContestResult.model_validate(row) for row in cached]
        rows = await provider.contest_results(handle)
        await self._cache.set(key, [row.model_dump(mode="json") for row in rows], self._history_ttl)
        return rows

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
        key = f"activity:{platform}:{handle}:{tz_offset_minutes}:{limit}"
        rows = await self._cache.get(key)
        if rows is None:
            rows = await provider.activity(handle, tz_offset_minutes, limit)
            await self._cache.set(key, rows, self._history_ttl)
        return rows
