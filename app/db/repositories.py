"""Database repositories for persistence, caching fallback, and Phase 2 alerts."""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Dict, Iterable, List, Optional, Tuple

from sqlalchemy import delete, func, select, update
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..schemas.models import (
    Contest,
    ContestCoachReport,
    DevicePreferencesPatchRequest,
    DeviceRegistrationRequest,
    HandleSyncItem,
    NotificationTone,
    ProblemCandidate,
    RivalSyncItem,
    UnifiedProfile,
)
from .models import AIReport, ContestCache, DeviceToken, NotificationLog, ProblemCatalog, ProfileSnapshot, Rival, User, UserHandle
from .session import Database

log = logging.getLogger(__name__)


def _string_list(raw: str) -> list[str]:
    try:
        values = json.loads(raw)
        return [str(v) for v in values] if isinstance(values, list) else []
    except ValueError:
        return []


def _ensure_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


@dataclass(frozen=True)
class ContestDelay:
    contest: Contest
    previous_start: datetime
    new_start: datetime

    @property
    def delay_minutes(self) -> int:
        return max(1, int(round((self.new_start - self.previous_start).total_seconds() / 60)))


@dataclass
class StoredDevice:
    id: Optional[int]
    token: str
    user_id: Optional[int]
    device_id: Optional[str]
    timezone: str
    platforms: List[str]
    quiet_start: Optional[str]
    quiet_end: Optional[str]
    tone: NotificationTone
    daily_cap: int
    updated_at: datetime
    handles: List[Tuple[str, str]] = field(default_factory=list)
    rivals: List[Tuple[Optional[int], str, str, Optional[int]]] = field(default_factory=list)


def _upsert(session: AsyncSession, model, rows: list[dict], keys: list[str]):
    insert = sqlite_insert if session.get_bind().dialect.name == "sqlite" else pg_insert
    statement = insert(model).values(rows)
    updates = {field: statement.excluded[field] for field in rows[0] if field not in keys}
    return statement.on_conflict_do_update(index_elements=keys, set_=updates)


async def load_profile(db: Database, key: str, max_age: float) -> UnifiedProfile | None:
    try:
        async with db.session() as sess:
            row = await sess.get(ProfileSnapshot, key)
            if row and (datetime.now(timezone.utc) - _ensure_utc(row.saved_at)).total_seconds() < max_age:
                return UnifiedProfile.model_validate_json(row.payload)
    except Exception:
        log.warning("Profile snapshot read failed")
    return None


async def save_profile(db: Database, key: str, profile: UnifiedProfile) -> None:
    row = dict(key=key, payload=profile.model_dump_json(), saved_at=datetime.now(timezone.utc))
    try:
        async with db.session() as sess:
            await sess.execute(_upsert(sess, ProfileSnapshot, [row], ["key"]))
            await sess.commit()
    except Exception:
        log.warning("Profile snapshot write failed")


class ContestCacheRepository:
    def __init__(self, db: Database):
        self._db = db

    async def upsert_many(self, contests: Iterable[Contest], synced_at: Optional[datetime] = None) -> List[ContestDelay]:
        items = {contest.id: contest for contest in contests}
        if not items:
            return []
        now = synced_at or datetime.now(timezone.utc)
        async with self._db.session() as sess:
            previous = await sess.execute(
                select(ContestCache.id, ContestCache.start_time).where(ContestCache.id.in_(items.keys()))
            )
            delays = []
            for cid, start in previous:
                old, new = _ensure_utc(start), _ensure_utc(items[cid].start_time)
                if (new - old).total_seconds() >= 60:
                    delays.append(ContestDelay(items[cid], old, new))
            rows = [dict(c.model_dump(), payload_json=c.model_dump_json(by_alias=True), synced_at=now)
                    for c in items.values()]
            for offset in range(0, len(rows), 400):
                await sess.execute(_upsert(sess, ContestCache, rows[offset:offset + 400], ["id"]))
            await sess.commit()
            return delays

    async def get_start_times(self) -> Dict[str, datetime]:
        async with self._db.session() as sess:
            rows = (await sess.execute(select(ContestCache.id, ContestCache.start_time))).all()
        return {cid: _ensure_utc(start) for cid, start in rows}

    async def get_active_for_platform(self, platform_id: str, now: Optional[datetime] = None) -> tuple[List[Contest], Optional[datetime]]:
        cutoff = now or datetime.now(timezone.utc)
        async with self._db.session() as sess:
            rows = await sess.scalars(select(ContestCache).where(
                ContestCache.platform_id == platform_id, ContestCache.end_time > cutoff,
            ).order_by(ContestCache.start_time))
        out: List[Contest] = []
        latest_sync: Optional[datetime] = None
        for row in rows:
            try:
                out.append(Contest.model_validate_json(row.payload_json))
                synced = _ensure_utc(row.synced_at)
                if latest_sync is None or synced > latest_sync:
                    latest_sync = synced
            except Exception as exc:
                log.warning("Skipping corrupt cached contest row %s: %r", row.id, exc)
        return out, latest_sync


async def _sync_user_handles_and_rivals(
    sess: AsyncSession,
    user_id: Optional[int],
    handles: Optional[List[HandleSyncItem]],
    rivals: Optional[List[RivalSyncItem]],
) -> None:
    if user_id is None:
        return
    if handles is not None:
        await sess.execute(delete(UserHandle).where(UserHandle.user_id == user_id))
        unique = {(h.platform_id, h.handle.strip()) for h in handles if h.handle.strip()}
        sess.add_all(UserHandle(user_id=user_id, platform_id=p, handle=h) for p, h in unique)
    if rivals is not None:
        rows = await sess.scalars(select(Rival).where(Rival.user_id == user_id))
        existing = {(r.platform_id, r.handle): r for r in rows}
        wanted = {(r.platform_id, r.handle.strip()): r.last_rating for r in rivals if r.handle.strip()}
        for (platform, handle), rating in wanted.items():
            row = existing.pop((platform, handle), None)
            if row is None:
                sess.add(Rival(user_id=user_id, platform_id=platform, handle=handle, last_rating=rating))
            elif row.last_rating is None:
                row.last_rating = rating
        for row in existing.values():
            await sess.delete(row)


def _to_stored_device(
    row: DeviceToken,
    device_id: Optional[str],
    handles: List[Tuple[str, str]],
    rivals: List[Tuple[Optional[int], str, str, Optional[int]]],
) -> StoredDevice:
    platforms = _string_list(row.platforms_json)
    tone: NotificationTone = "professional" if row.tone == "professional" else "spicy"
    return StoredDevice(
        id=row.id,
        token=row.token,
        user_id=row.user_id,
        device_id=device_id,
        timezone=row.timezone or "UTC",
        platforms=platforms,
        quiet_start=row.quiet_start,
        quiet_end=row.quiet_end,
        tone=tone,
        daily_cap=max(0, int(row.daily_cap)),
        updated_at=_ensure_utc(row.updated_at),
        handles=handles,
        rivals=rivals,
    )


class NotificationRepository:
    def __init__(self, db: Database):
        self._db = db

    async def upsert_device(self, req: DeviceRegistrationRequest) -> StoredDevice:
        return await self._save_device(req)

    async def patch_device(self, req: DevicePreferencesPatchRequest) -> Optional[StoredDevice]:
        return await self._save_device(req)

    async def _save_device(self, req: DeviceRegistrationRequest | DevicePreferencesPatchRequest) -> Optional[StoredDevice]:
        registering = isinstance(req, DeviceRegistrationRequest)
        async with self._db.session() as sess:
            row = await sess.scalar(select(DeviceToken).where(DeviceToken.token == req.token))
            if row is None:
                if not registering:
                    return None
                row = DeviceToken(token=req.token)
                sess.add(row)
            for field_name in ("timezone", "quiet_start", "quiet_end", "tone", "daily_cap"):
                value = getattr(req, field_name)
                if registering or value is not None:
                    setattr(row, field_name, value)
            if req.platforms is not None:
                row.platforms_json = json.dumps(list(dict.fromkeys(req.platforms)))
            if not registering and req.clear_quiet_hours:
                row.quiet_start = row.quiet_end = None
            row.updated_at = datetime.now(timezone.utc)
            if req.device_id:
                values = dict(device_id=req.device_id, timezone=row.timezone, updated_at=row.updated_at)
                stmt = _upsert(sess, User, [values], ["device_id"]).returning(User.id)
                row.user_id = await sess.scalar(stmt)
            device_id = req.device_id or await sess.scalar(select(User.device_id).where(User.id == row.user_id))
            await _sync_user_handles_and_rivals(sess, row.user_id, req.handles, req.rivals)
            await sess.commit()
            return _to_stored_device(row, device_id, [], [])

    async def list_devices(self) -> List[StoredDevice]:
        async with self._db.session() as sess:
            rows = (await sess.execute(select(DeviceToken))).scalars().all()
            if not rows:
                return []
            user_ids = {row.user_id for row in rows if row.user_id is not None}
            users = dict((await sess.execute(select(User.id, User.device_id).where(User.id.in_(user_ids)))).all())
            handles, rivals = {}, {}
            for h in await sess.scalars(select(UserHandle).where(UserHandle.user_id.in_(user_ids))):
                handles.setdefault(h.user_id, []).append((h.platform_id, h.handle))
            for r in await sess.scalars(select(Rival).where(Rival.user_id.in_(user_ids))):
                rivals.setdefault(r.user_id, []).append((r.id, r.platform_id, r.handle, r.last_rating))
            return [
                _to_stored_device(row, users.get(row.user_id), handles.get(row.user_id, []), rivals.get(row.user_id, []))
                for row in rows
            ]

    async def update_rival_rating(self, user_id: Optional[int], platform_id: str, handle: str, new_rating: int) -> None:
        if user_id is None:
            return
        async with self._db.session() as sess:
            await sess.execute(update(Rival).where(
                Rival.user_id == user_id, Rival.platform_id == platform_id, Rival.handle == handle,
            ).values(last_rating=new_rating, updated_at=datetime.now(timezone.utc)))
            await sess.commit()

    async def is_deduped(self, dedupe_key: str) -> bool:
        async with self._db.session() as sess:
            stmt = select(NotificationLog.id).where(NotificationLog.dedupe_key == dedupe_key)
            return await sess.scalar(stmt) is not None

    async def count_sent_since(self, device_token_id: int, since_utc: datetime) -> int:
        async with self._db.session() as sess:
            return await sess.scalar(select(func.count(NotificationLog.id)).where(
                NotificationLog.device_token_id == device_token_id, NotificationLog.sent_at >= since_utc,
            ))

    async def record_log(
        self, dedupe_key: str, event_type: str, channel: str, payload: dict, *,
        device_token_id: Optional[int], user_id: Optional[int], sent_at: datetime,
    ) -> bool:
        async with self._db.session() as sess:
            insert = sqlite_insert if self._db.is_sqlite else pg_insert
            stmt = insert(NotificationLog).values(
                user_id=user_id, device_token_id=device_token_id, dedupe_key=dedupe_key,
                event_type=event_type, channel=channel, sent_at=sent_at, payload_json=json.dumps(payload),
            ).on_conflict_do_nothing(index_elements=["dedupe_key"]).returning(NotificationLog.id)
            inserted = await sess.scalar(stmt)
            await sess.commit()
            return inserted is not None

    async def release_log(self, key: str) -> None:
        async with self._db.session() as sess:
            await sess.execute(delete(NotificationLog).where(NotificationLog.dedupe_key == key))
            await sess.commit()


class CatalogRepository:
    def __init__(self, db: Database):
        self._db = db

    async def upsert_many(self, problems: Iterable[ProblemCandidate]) -> int:
        now = datetime.now(timezone.utc)
        unique = {(p.platform_id, p.problem_id): p for p in problems}
        rows = [dict(p.model_dump(exclude={"tags"}), tags_json=json.dumps(p.tags), updated_at=now)
                for p in unique.values()]
        async with self._db.session() as sess:
            for offset in range(0, len(rows), 400):
                await sess.execute(_upsert(sess, ProblemCatalog, rows[offset:offset + 400], ["platform_id", "problem_id"]))
            await sess.commit()
        return len(rows)

    async def find_candidates(
        self,
        platform_id: str,
        *,
        min_rating: int,
        max_rating: int,
        target_tags: List[str],
        exclude_ids: set[str],
        limit: int = 5,
    ) -> List[ProblemCandidate]:
        stmt = select(ProblemCatalog).where(
            ProblemCatalog.platform_id == platform_id,
            ProblemCatalog.rating.is_(None) | ProblemCatalog.rating.between(min_rating - 250, max_rating + 250),
        )
        wanted = {tag.lower() for tag in target_tags}
        mid = (min_rating + max_rating) / 2

        def score(problem: ProblemCandidate):
            overlap = sum(tag.lower() in wanted for tag in problem.tags)
            return -overlap, abs((problem.rating or mid) - mid), problem.problem_id

        strict, relaxed = [], []
        async with self._db.session() as sess:
            for row in await sess.scalars(stmt):
                if row.problem_id in exclude_ids:
                    continue
                candidate = ProblemCandidate(
                    platform_id=row.platform_id, problem_id=row.problem_id, name=row.name, rating=row.rating,
                    tags=_string_list(row.tags_json), url=row.url,
                )
                if row.rating is not None and min_rating <= row.rating <= max_rating:
                    strict.append(candidate)
                else:
                    relaxed.append(candidate)
        chosen = sorted(strict, key=score)[:limit]
        if len(chosen) < min(3, limit):
            chosen.extend(sorted(relaxed, key=score)[:limit - len(chosen)])
        return chosen


class AIReportRepository:
    def __init__(self, db: Database):
        self._db = db

    async def get(self, platform_id: str, handle: str, contest_id: str) -> Optional[ContestCoachReport]:
        async with self._db.session() as sess:
            row = await sess.scalar(select(AIReport).filter_by(
                platform_id=platform_id, handle=handle.strip().lower(), contest_id=contest_id.strip(),
            ))
        if row is None:
            return None
        try:
            report = ContestCoachReport.model_validate_json(row.report_json)
            return report.model_copy(update={"cached": True})
        except Exception as exc:
            log.warning("Corrupt AIReport row %s ignored: %r", row.id, exc)
            return None

    async def save(self, report: ContestCoachReport) -> None:
        row = dict(
            platform_id=report.platform_id, handle=report.handle.strip().lower(), contest_id=report.contest_id.strip(),
            report_json=report.model_copy(update={"cached": False}).model_dump_json(by_alias=True),
            provider=report.provider, created_at=datetime.now(timezone.utc),
        )
        async with self._db.session() as sess:
            await sess.execute(_upsert(sess, AIReport, [row], ["platform_id", "handle", "contest_id"]))
            await sess.commit()
