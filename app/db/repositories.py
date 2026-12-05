"""Database repositories for persistence, caching fallback, and Phase 2 alerts."""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Dict, Iterable, List, Optional, Tuple

from sqlalchemy import delete, func, select
from sqlalchemy.exc import IntegrityError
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
)
from .models import AIReport, ContestCache, DeviceToken, NotificationLog, ProblemCatalog, Rival, User, UserHandle
from .session import Database

log = logging.getLogger(__name__)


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


class ContestCacheRepository:
    def __init__(self, db: Database):
        self._db = db

    async def upsert_many(self, contests: Iterable[Contest], synced_at: Optional[datetime] = None) -> List[ContestDelay]:
        items = list(contests)
        if not items:
            return []
        now = synced_at or datetime.now(timezone.utc)
        async with self._db.session() as sess:
            delays = await self._upsert_with_session(sess, items, now)
            await sess.commit()
            return delays

    @staticmethod
    async def _upsert_with_session(sess: AsyncSession, items: List[Contest], now: datetime) -> List[ContestDelay]:
        ids = [c.id for c in items]
        existing_rows = (
            await sess.execute(select(ContestCache).where(ContestCache.id.in_(ids)))
        ).scalars().all()
        by_id = {row.id: row for row in existing_rows}
        delays: List[ContestDelay] = []

        for c in items:
            payload = c.model_dump_json(by_alias=True)
            new_start = _ensure_utc(c.start_time)
            new_end = _ensure_utc(c.end_time)
            row = by_id.get(c.id)
            if row is None:
                sess.add(
                    ContestCache(
                        id=c.id,
                        platform_id=c.platform_id,
                        external_id=c.external_id,
                        name=c.name,
                        start_time=new_start,
                        end_time=new_end,
                        duration_seconds=c.duration_seconds,
                        url=c.url,
                        is_rated=c.is_rated,
                        phase=c.phase,
                        payload_json=payload,
                        synced_at=now,
                    )
                )
            else:
                prev_start = _ensure_utc(row.start_time)
                if (new_start - prev_start).total_seconds() >= 60:
                    delays.append(ContestDelay(contest=c, previous_start=prev_start, new_start=new_start))
                row.name = c.name
                row.start_time = new_start
                row.end_time = new_end
                row.duration_seconds = c.duration_seconds
                row.url = c.url
                row.is_rated = c.is_rated
                row.phase = c.phase
                row.payload_json = payload
                row.synced_at = now
        return delays

    async def get_start_times(self) -> Dict[str, datetime]:
        async with self._db.session() as sess:
            rows = (await sess.execute(select(ContestCache.id, ContestCache.start_time))).all()
        return {cid: _ensure_utc(start) for cid, start in rows}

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


async def _ensure_user(sess: AsyncSession, device_id: Optional[str], tz: str) -> Optional[User]:
    if not device_id:
        return None
    user = (await sess.execute(select(User).where(User.device_id == device_id))).scalar_one_or_none()
    if user is None:
        user = User(device_id=device_id, timezone=tz)
        sess.add(user)
        await sess.flush()
    else:
        user.timezone = tz
        user.updated_at = datetime.now(timezone.utc)
    return user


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
        seen: set[tuple[str, str]] = set()
        for h in handles:
            key = (h.platform_id, h.handle.strip())
            if not key[1] or key in seen:
                continue
            seen.add(key)
            sess.add(UserHandle(user_id=user_id, platform_id=key[0], handle=key[1]))
    if rivals is not None:
        existing = {
            (r.platform_id, r.handle): r
            for r in (await sess.execute(select(Rival).where(Rival.user_id == user_id))).scalars().all()
        }
        wanted: set[tuple[str, str]] = set()
        for item in rivals:
            handle = item.handle.strip()
            if not handle:
                continue
            key = (item.platform_id, handle)
            wanted.add(key)
            row = existing.get(key)
            if row is None:
                sess.add(
                    Rival(
                        user_id=user_id,
                        platform_id=item.platform_id,
                        handle=handle,
                        last_rating=item.last_rating,
                    )
                )
            elif item.last_rating is not None and row.last_rating is None:
                row.last_rating = item.last_rating
        for key, row in existing.items():
            if key not in wanted:
                await sess.delete(row)


def _to_stored_device(
    row: DeviceToken,
    device_id: Optional[str],
    handles: List[Tuple[str, str]],
    rivals: List[Tuple[Optional[int], str, str, Optional[int]]],
) -> StoredDevice:
    try:
        platforms = json.loads(row.platforms_json or "[]")
        if not isinstance(platforms, list):
            platforms = []
    except Exception:
        platforms = []
    tone: NotificationTone = "professional" if row.tone == "professional" else "spicy"
    return StoredDevice(
        id=row.id,
        token=row.token,
        user_id=row.user_id,
        device_id=device_id,
        timezone=row.timezone or "UTC",
        platforms=[str(p) for p in platforms],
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
        now = datetime.now(timezone.utc)
        async with self._db.session() as sess:
            user = await _ensure_user(sess, req.device_id, req.timezone)
            row = (await sess.execute(select(DeviceToken).where(DeviceToken.token == req.token))).scalar_one_or_none()
            if row is None:
                row = DeviceToken(
                    user_id=user.id if user else None,
                    token=req.token,
                    timezone=req.timezone,
                    platforms_json=json.dumps(list(dict.fromkeys(req.platforms))),
                    quiet_start=req.quiet_start,
                    quiet_end=req.quiet_end,
                    tone=req.tone,
                    daily_cap=req.daily_cap,
                    created_at=now,
                    updated_at=now,
                )
                sess.add(row)
                await sess.flush()
            else:
                if user is not None:
                    row.user_id = user.id
                row.timezone = req.timezone
                row.platforms_json = json.dumps(list(dict.fromkeys(req.platforms)))
                row.quiet_start = req.quiet_start
                row.quiet_end = req.quiet_end
                row.tone = req.tone
                row.daily_cap = req.daily_cap
                row.updated_at = now

            await _sync_user_handles_and_rivals(sess, row.user_id, req.handles, req.rivals)
            await sess.commit()
            return await self._hydrate_device(sess, row)

    async def patch_device(self, req: DevicePreferencesPatchRequest) -> Optional[StoredDevice]:
        now = datetime.now(timezone.utc)
        async with self._db.session() as sess:
            row = (await sess.execute(select(DeviceToken).where(DeviceToken.token == req.token))).scalar_one_or_none()
            if row is None:
                return None
            if req.device_id:
                user = await _ensure_user(sess, req.device_id, req.timezone or row.timezone)
                if user is not None:
                    row.user_id = user.id
            if req.timezone is not None:
                row.timezone = req.timezone
            if req.platforms is not None:
                row.platforms_json = json.dumps(list(dict.fromkeys(req.platforms)))
            if req.clear_quiet_hours:
                row.quiet_start = None
                row.quiet_end = None
            else:
                if req.quiet_start is not None:
                    row.quiet_start = req.quiet_start
                if req.quiet_end is not None:
                    row.quiet_end = req.quiet_end
            if req.tone is not None:
                row.tone = req.tone
            if req.daily_cap is not None:
                row.daily_cap = req.daily_cap
            row.updated_at = now

            await _sync_user_handles_and_rivals(sess, row.user_id, req.handles, req.rivals)
            await sess.commit()
            return await self._hydrate_device(sess, row)

    async def _hydrate_device(self, sess: AsyncSession, row: DeviceToken) -> StoredDevice:
        device_id: Optional[str] = None
        handles: List[Tuple[str, str]] = []
        rivals: List[Tuple[Optional[int], str, str, Optional[int]]] = []
        if row.user_id is not None:
            user = (await sess.execute(select(User).where(User.id == row.user_id))).scalar_one_or_none()
            device_id = user.device_id if user else None
            handles = [
                (h.platform_id, h.handle)
                for h in (await sess.execute(select(UserHandle).where(UserHandle.user_id == row.user_id))).scalars().all()
            ]
            rivals = [
                (r.id, r.platform_id, r.handle, r.last_rating)
                for r in (await sess.execute(select(Rival).where(Rival.user_id == row.user_id))).scalars().all()
            ]
        return _to_stored_device(row, device_id, handles, rivals)

    async def list_devices(self) -> List[StoredDevice]:
        async with self._db.session() as sess:
            rows = (await sess.execute(select(DeviceToken))).scalars().all()
            if not rows:
                return []
            user_ids = list({r.user_id for r in rows if r.user_id is not None})
            users_by_id: Dict[int, User] = {}
            handles_by_uid: Dict[int, List[Tuple[str, str]]] = {}
            rivals_by_uid: Dict[int, List[Tuple[Optional[int], str, str, Optional[int]]]] = {}
            if user_ids:
                for u in (await sess.execute(select(User).where(User.id.in_(user_ids)))).scalars().all():
                    users_by_id[u.id] = u
                for h in (await sess.execute(select(UserHandle).where(UserHandle.user_id.in_(user_ids)))).scalars().all():
                    handles_by_uid.setdefault(h.user_id, []).append((h.platform_id, h.handle))
                for r in (await sess.execute(select(Rival).where(Rival.user_id.in_(user_ids)))).scalars().all():
                    rivals_by_uid.setdefault(r.user_id, []).append((r.id, r.platform_id, r.handle, r.last_rating))
            out: List[StoredDevice] = []
            for row in rows:
                uid = row.user_id
                dev_id = users_by_id[uid].device_id if uid is not None and uid in users_by_id else None
                out.append(
                    _to_stored_device(
                        row,
                        dev_id,
                        handles_by_uid.get(uid or -1, []),
                        rivals_by_uid.get(uid or -1, []),
                    )
                )
            return out

    async def update_rival_rating(self, user_id: Optional[int], platform_id: str, handle: str, new_rating: int) -> None:
        if user_id is None:
            return
        async with self._db.session() as sess:
            row = (
                await sess.execute(
                    select(Rival).where(
                        Rival.user_id == user_id,
                        Rival.platform_id == platform_id,
                        Rival.handle == handle,
                    )
                )
            ).scalar_one_or_none()
            if row is not None:
                row.last_rating = new_rating
                row.updated_at = datetime.now(timezone.utc)
                await sess.commit()

    async def is_deduped(self, dedupe_key: str) -> bool:
        async with self._db.session() as sess:
            existing = (
                await sess.execute(select(NotificationLog.id).where(NotificationLog.dedupe_key == dedupe_key))
            ).scalar_one_or_none()
            return existing is not None

    async def count_sent_since(self, device_token_id: Optional[int], since_utc: datetime) -> int:
        if device_token_id is None:
            return 0
        async with self._db.session() as sess:
            count = (
                await sess.execute(
                    select(func.count(NotificationLog.id)).where(
                        NotificationLog.device_token_id == device_token_id,
                        NotificationLog.sent_at >= _ensure_utc(since_utc),
                    )
                )
            ).scalar_one()
            return int(count or 0)

    async def record_log(
        self,
        dedupe_key: str,
        event_type: str,
        channel: str,
        payload: dict,
        *,
        device_token_id: Optional[int] = None,
        user_id: Optional[int] = None,
        sent_at: Optional[datetime] = None,
    ) -> bool:
        ts = _ensure_utc(sent_at or datetime.now(timezone.utc))
        async with self._db.session() as sess:
            sess.add(
                NotificationLog(
                    user_id=user_id,
                    device_token_id=device_token_id,
                    dedupe_key=dedupe_key,
                    event_type=event_type,
                    channel=channel,
                    sent_at=ts,
                    payload_json=json.dumps(payload),
                )
            )
            try:
                await sess.commit()
                return True
            except IntegrityError:
                await sess.rollback()
                return False


class InMemoryNotificationRepository:
    """Zero-DB fallback repository so local dev without Postgres/SQLite still works."""

    def __init__(self) -> None:
        self._devices: Dict[str, StoredDevice] = {}
        self._next_id = 1
        self._logs: List[Tuple[str, Optional[int], datetime]] = []
        self._dedupe: set[str] = set()

    async def upsert_device(self, req: DeviceRegistrationRequest) -> StoredDevice:
        now = datetime.now(timezone.utc)
        existing = self._devices.get(req.token)
        dev_id = existing.id if existing else self._next_id
        if existing is None:
            self._next_id += 1
        handles = [(h.platform_id, h.handle.strip()) for h in (req.handles or []) if h.handle.strip()]
        rivals = [(None, r.platform_id, r.handle.strip(), r.last_rating) for r in (req.rivals or []) if r.handle.strip()]
        stored = StoredDevice(
            id=dev_id,
            token=req.token,
            user_id=dev_id,
            device_id=req.device_id,
            timezone=req.timezone,
            platforms=list(dict.fromkeys(req.platforms)),
            quiet_start=req.quiet_start,
            quiet_end=req.quiet_end,
            tone=req.tone,
            daily_cap=req.daily_cap,
            updated_at=now,
            handles=handles if req.handles is not None else (existing.handles if existing else []),
            rivals=rivals if req.rivals is not None else (existing.rivals if existing else []),
        )
        self._devices[req.token] = stored
        return stored

    async def patch_device(self, req: DevicePreferencesPatchRequest) -> Optional[StoredDevice]:
        existing = self._devices.get(req.token)
        if existing is None:
            return None
        if req.device_id is not None:
            existing.device_id = req.device_id
        if req.timezone is not None:
            existing.timezone = req.timezone
        if req.platforms is not None:
            existing.platforms = list(dict.fromkeys(req.platforms))
        if req.clear_quiet_hours:
            existing.quiet_start = None
            existing.quiet_end = None
        else:
            if req.quiet_start is not None:
                existing.quiet_start = req.quiet_start
            if req.quiet_end is not None:
                existing.quiet_end = req.quiet_end
        if req.tone is not None:
            existing.tone = req.tone
        if req.daily_cap is not None:
            existing.daily_cap = req.daily_cap
        if req.handles is not None:
            existing.handles = [(h.platform_id, h.handle.strip()) for h in req.handles if h.handle.strip()]
        if req.rivals is not None:
            existing.rivals = [(None, r.platform_id, r.handle.strip(), r.last_rating) for r in req.rivals if r.handle.strip()]
        existing.updated_at = datetime.now(timezone.utc)
        return existing

    async def list_devices(self) -> List[StoredDevice]:
        return list(self._devices.values())

    async def update_rival_rating(self, user_id: Optional[int], platform_id: str, handle: str, new_rating: int) -> None:
        for d in self._devices.values():
            if d.user_id == user_id:
                d.rivals = [
                    (rid, p, h, new_rating if (p == platform_id and h == handle) else r)
                    for (rid, p, h, r) in d.rivals
                ]

    async def is_deduped(self, dedupe_key: str) -> bool:
        return dedupe_key in self._dedupe

    async def count_sent_since(self, device_token_id: Optional[int], since_utc: datetime) -> int:
        cutoff = _ensure_utc(since_utc)
        return sum(1 for _, dev_id, ts in self._logs if dev_id == device_token_id and ts >= cutoff)

    async def record_log(
        self,
        dedupe_key: str,
        event_type: str,
        channel: str,
        payload: dict,
        *,
        device_token_id: Optional[int] = None,
        user_id: Optional[int] = None,
        sent_at: Optional[datetime] = None,
    ) -> bool:
        if dedupe_key in self._dedupe:
            return False
        self._dedupe.add(dedupe_key)
        self._logs.append((dedupe_key, device_token_id, _ensure_utc(sent_at or datetime.now(timezone.utc))))
        return True


def _rank_candidates(
    rows: Iterable[ProblemCandidate],
    *,
    min_rating: int,
    max_rating: int,
    target_tags: List[str],
    exclude_ids: set[str],
    limit: int,
) -> List[ProblemCandidate]:
    wanted_tags = {t.lower() for t in target_tags}
    mid = (min_rating + max_rating) / 2.0
    strict: List[Tuple[int, float, ProblemCandidate]] = []
    relaxed: List[Tuple[int, float, ProblemCandidate]] = []

    for c in rows:
        if c.problem_id in exclude_ids:
            continue
        overlap = sum(1 for t in c.tags if t.lower() in wanted_tags)
        dist = abs((c.rating or mid) - mid)
        score = (-overlap, dist, c.problem_id)
        if c.rating is not None and min_rating <= c.rating <= max_rating:
            strict.append((score[0], score[1], c))
        elif c.rating is None or (min_rating - 250 <= c.rating <= max_rating + 250):
            relaxed.append((score[0], score[1], c))

    strict.sort(key=lambda item: (item[0], item[1], item[2].problem_id))
    relaxed.sort(key=lambda item: (item[0], item[1], item[2].problem_id))
    chosen = [item[2] for item in strict[:limit]]
    if len(chosen) < min(3, limit):
        seen = {c.problem_id for c in chosen}
        for _, _, item in relaxed:
            if item.problem_id not in seen:
                chosen.append(item)
                seen.add(item.problem_id)
            if len(chosen) >= limit:
                break
    return chosen


class CatalogRepository:
    def __init__(self, db: Database):
        self._db = db

    async def upsert_many(self, problems: Iterable[ProblemCandidate]) -> int:
        items = list(problems)
        if not items:
            return 0
        now = datetime.now(timezone.utc)
        total = 0
        async with self._db.session() as sess:
            for offset in range(0, len(items), 400):
                chunk = items[offset : offset + 400]
                pids = list({p.platform_id for p in chunk})
                prob_ids = [p.problem_id for p in chunk]
                existing_rows = (
                    await sess.execute(
                        select(ProblemCatalog).where(
                            ProblemCatalog.platform_id.in_(pids),
                            ProblemCatalog.problem_id.in_(prob_ids),
                        )
                    )
                ).scalars().all()
                by_key = {(r.platform_id, r.problem_id): r for r in existing_rows}

                for p in chunk:
                    key = (p.platform_id, p.problem_id)
                    tags_str = json.dumps(p.tags)
                    row = by_key.get(key)
                    if row is None:
                        sess.add(
                            ProblemCatalog(
                                platform_id=p.platform_id,
                                problem_id=p.problem_id,
                                name=p.name,
                                rating=p.rating,
                                tags_json=tags_str,
                                url=p.url,
                                updated_at=now,
                            )
                        )
                    else:
                        row.name = p.name
                        row.rating = p.rating
                        row.tags_json = tags_str
                        row.url = p.url
                        row.updated_at = now
                    total += 1
            await sess.commit()
        return total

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
        async with self._db.session() as sess:
            rows = (
                await sess.execute(
                    select(ProblemCatalog).where(ProblemCatalog.platform_id == platform_id)
                )
            ).scalars().all()
        candidates: List[ProblemCandidate] = []
        for row in rows:
            try:
                tags = json.loads(row.tags_json or "[]")
            except Exception:
                tags = []
            candidates.append(
                ProblemCandidate(
                    platform_id=row.platform_id,  # type: ignore[arg-type]
                    problem_id=row.problem_id,
                    name=row.name,
                    rating=row.rating,
                    tags=[str(t) for t in tags] if isinstance(tags, list) else [],
                    url=row.url,
                )
            )
        return _rank_candidates(
            candidates,
            min_rating=min_rating,
            max_rating=max_rating,
            target_tags=target_tags,
            exclude_ids=exclude_ids,
            limit=limit,
        )


class InMemoryCatalogRepository:
    def __init__(self) -> None:
        self._store: Dict[Tuple[str, str], ProblemCandidate] = {}

    async def upsert_many(self, problems: Iterable[ProblemCandidate]) -> int:
        count = 0
        for p in problems:
            self._store[(p.platform_id, p.problem_id)] = p
            count += 1
        return count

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
        rows = [c for (pid, _), c in self._store.items() if pid == platform_id]
        return _rank_candidates(
            rows,
            min_rating=min_rating,
            max_rating=max_rating,
            target_tags=target_tags,
            exclude_ids=exclude_ids,
            limit=limit,
        )


class AIReportRepository:
    def __init__(self, db: Database):
        self._db = db

    async def get(self, platform_id: str, handle: str, contest_id: str) -> Optional[ContestCoachReport]:
        norm_handle = handle.strip().lower()
        async with self._db.session() as sess:
            row = (
                await sess.execute(
                    select(AIReport).where(
                        AIReport.platform_id == platform_id,
                        AIReport.handle == norm_handle,
                        AIReport.contest_id == contest_id.strip(),
                    )
                )
            ).scalar_one_or_none()
        if row is None:
            return None
        try:
            report = ContestCoachReport.model_validate(json.loads(row.report_json))
            return report.model_copy(update={"cached": True})
        except Exception as exc:
            log.warning("Corrupt AIReport row %s ignored: %r", row.id, exc)
            return None

    async def save(self, report: ContestCoachReport) -> None:
        norm_handle = report.handle.strip().lower()
        cid = report.contest_id.strip()
        payload = report.model_copy(update={"cached": False}).model_dump_json(by_alias=True)
        now = datetime.now(timezone.utc)
        async with self._db.session() as sess:
            row = (
                await sess.execute(
                    select(AIReport).where(
                        AIReport.platform_id == report.platform_id,
                        AIReport.handle == norm_handle,
                        AIReport.contest_id == cid,
                    )
                )
            ).scalar_one_or_none()
            if row is None:
                sess.add(
                    AIReport(
                        platform_id=report.platform_id,
                        handle=norm_handle,
                        contest_id=cid,
                        report_json=payload,
                        provider=report.provider,
                        created_at=now,
                    )
                )
            else:
                row.report_json = payload
                row.provider = report.provider
                row.created_at = now
            await sess.commit()


class InMemoryAIReportRepository:
    def __init__(self) -> None:
        self._store: Dict[Tuple[str, str, str], ContestCoachReport] = {}

    async def get(self, platform_id: str, handle: str, contest_id: str) -> Optional[ContestCoachReport]:
        hit = self._store.get((platform_id, handle.strip().lower(), contest_id.strip()))
        return hit.model_copy(update={"cached": True}) if hit is not None else None

    async def save(self, report: ContestCoachReport) -> None:
        key = (report.platform_id, report.handle.strip().lower(), report.contest_id.strip())
        self._store[key] = report.model_copy(update={"cached": False})
