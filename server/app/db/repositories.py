"""Database repositories for Phase 1 persistence and fallback."""

from __future__ import annotations

import json
import logging
from datetime import datetime, timezone
from typing import Iterable, List, Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..schemas.models import Contest
from .models import ContestCache
from .session import Database

log = logging.getLogger(__name__)


def _ensure_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


class ContestCacheRepository:
    def __init__(self, db: Database):
        self._db = db

    async def upsert_many(self, contests: Iterable[Contest], synced_at: Optional[datetime] = None) -> None:
        items = list(contests)
        if not items:
            return
        now = synced_at or datetime.now(timezone.utc)
        async with self._db.session() as sess:
            await self._upsert_with_session(sess, items, now)
            await sess.commit()

    @staticmethod
    async def _upsert_with_session(sess: AsyncSession, items: List[Contest], now: datetime) -> None:
        ids = [c.id for c in items]
        existing_rows = (
            await sess.execute(select(ContestCache).where(ContestCache.id.in_(ids)))
        ).scalars().all()
        by_id = {row.id: row for row in existing_rows}

        for c in items:
            payload = c.model_dump_json(by_alias=True)
            row = by_id.get(c.id)
            if row is None:
                sess.add(
                    ContestCache(
                        id=c.id,
                        platform_id=c.platform_id,
                        external_id=c.external_id,
                        name=c.name,
                        start_time=_ensure_utc(c.start_time),
                        end_time=_ensure_utc(c.end_time),
                        duration_seconds=c.duration_seconds,
                        url=c.url,
                        is_rated=c.is_rated,
                        phase=c.phase,
                        payload_json=payload,
                        synced_at=now,
                    )
                )
            else:
                row.name = c.name
                row.start_time = _ensure_utc(c.start_time)
                row.end_time = _ensure_utc(c.end_time)
                row.duration_seconds = c.duration_seconds
                row.url = c.url
                row.is_rated = c.is_rated
                row.phase = c.phase
                row.payload_json = payload
                row.synced_at = now

    async def get_active_for_platform(self, platform_id: str, now: Optional[datetime] = None) -> tuple[List[Contest], Optional[datetime]]:
        cutoff = now or datetime.now(timezone.utc)
        async with self._db.session() as sess:
            rows = (
                await sess.execute(
                    select(ContestCache)
                    .where(ContestCache.platform_id == platform_id)
                    .where(ContestCache.end_time > cutoff)
                    .order_by(ContestCache.start_time.asc())
                )
            ).scalars().all()
        out: List[Contest] = []
        latest_sync: Optional[datetime] = None
        for row in rows:
            try:
                out.append(Contest.model_validate(json.loads(row.payload_json)))
                synced = _ensure_utc(row.synced_at)
                if latest_sync is None or synced > latest_sync:
                    latest_sync = synced
            except Exception as exc:
                log.warning("Skipping corrupt cached contest row %s: %r", row.id, exc)
        return out, latest_sync
