"""Smart retention alert orchestrator: topic broadcasts, delay detection, personalized alerts."""

from __future__ import annotations

import json
import logging
import re
from datetime import datetime, time, timezone
from typing import Any, Callable, Dict, List, Optional, Protocol, Tuple
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from ..core.cache import CacheManager
from ..core.errors import NotFoundError, ValidationError
from ..db.repositories import (
    ContestCacheRepository,
    ContestDelay,
    InMemoryNotificationRepository,
    NotificationRepository,
    StoredDevice,
)
from ..providers.base import utcnow
from ..schemas.models import (
    Contest,
    DevicePreferencesPatchRequest,
    DevicePreferencesResponse,
    DeviceRegistrationRequest,
    DispatchAlertsResponse,
    DispatchDecision,
    NotificationEventType,
    NotificationTone,
    PlatformId,
)
from .contest_service import ContestService
from .notification_copy import render_notification
from .profile_service import ProfileService

log = logging.getLogger(__name__)

TOPIC_PLATFORMS: Tuple[PlatformId, ...] = ("codeforces", "leetcode", "codechef", "atcoder")
_HHMM_RE = re.compile(r"^(?:[01]\d|2[0-3]):[0-5]\d$")


class PushSender(Protocol):
    @property
    def dry_run_only(self) -> bool: ...

    async def send_topic(self, topic: str, title: str, body: str, data: Dict[str, str]) -> str: ...

    async def send_token(self, token: str, title: str, body: str, data: Dict[str, str]) -> str: ...


class FirebasePushSender:
    """FCM Admin SDK sender with automatic dry-run fallback when credentials are absent."""

    def __init__(self, credentials_json: str = ""):
        self._credentials_json = credentials_json.strip()
        self._app: Any = None
        self._messaging: Any = None
        self._dry_run = not bool(self._credentials_json)

    @property
    def dry_run_only(self) -> bool:
        if self._dry_run:
            return True
        return not self._ensure_initialized()

    def _ensure_initialized(self) -> bool:
        if self._messaging is not None:
            return True
        if not self._credentials_json:
            return False
        try:
            import firebase_admin  # type: ignore
            from firebase_admin import credentials, messaging  # type: ignore

            try:
                self._app = firebase_admin.get_app()
            except ValueError:
                info = json.loads(self._credentials_json)
                cred = credentials.Certificate(info)
                self._app = firebase_admin.initialize_app(cred)
            self._messaging = messaging
            return True
        except Exception as exc:
            log.warning("Firebase Admin initialization skipped; falling back to dry-run: %r", exc)
            self._dry_run = True
            return False

    async def send_topic(self, topic: str, title: str, body: str, data: Dict[str, str]) -> str:
        if self.dry_run_only:
            return f"dry-run:topic:{topic}"
        msg = self._messaging.Message(
            notification=self._messaging.Notification(title=title, body=body),
            data=data,
            topic=topic,
        )
        return str(self._messaging.send(msg))

    async def send_token(self, token: str, title: str, body: str, data: Dict[str, str]) -> str:
        if self.dry_run_only:
            return "dry-run:token"
        msg = self._messaging.Message(
            notification=self._messaging.Notification(title=title, body=body),
            data=data,
            token=token,
        )
        return str(self._messaging.send(msg))


def topic_name(platform_id: str) -> str:
    return f"alerts_{platform_id}"


def topics_for_platforms(platforms: List[str]) -> List[str]:
    allowed = set(TOPIC_PLATFORMS)
    return [topic_name(p) for p in dict.fromkeys(platforms) if p in allowed]


def validate_timezone(tz_name: str) -> str:
    try:
        ZoneInfo(tz_name)
        return tz_name
    except (ZoneInfoNotFoundError, ValueError) as exc:
        raise ValidationError(f"Unknown timezone '{tz_name}'") from exc


def validate_hhmm(value: Optional[str], field_name: str) -> Optional[str]:
    if value is None:
        return None
    cleaned = value.strip()
    if not cleaned:
        return None
    if not _HHMM_RE.match(cleaned):
        raise ValidationError(f"{field_name} must be HH:MM (00:00–23:59)")
    return cleaned


def _parse_time(hhmm: Optional[str]) -> Optional[time]:
    if not hhmm or not _HHMM_RE.match(hhmm):
        return None
    hh, mm = hhmm.split(":")
    return time(int(hh), int(mm))


def _zone_or_utc(tz_name: str) -> ZoneInfo:
    try:
        return ZoneInfo(tz_name)
    except Exception:
        return ZoneInfo("UTC")


def is_in_quiet_hours(
    now_utc: datetime,
    tz_name: str,
    quiet_start: Optional[str],
    quiet_end: Optional[str],
) -> bool:
    """Return True when the user's local clock falls inside quiet_start..quiet_end."""
    start = _parse_time(quiet_start)
    end = _parse_time(quiet_end)
    if start is None or end is None or start == end:
        return False
    local_now = now_utc.astimezone(_zone_or_utc(tz_name)).time().replace(tzinfo=None)
    if start < end:
        return start <= local_now < end
    # Overnight quiet window (e.g. 23:00 -> 07:00)
    return local_now >= start or local_now < end


def local_day_bounds_utc(now_utc: datetime, tz_name: str) -> Tuple[str, datetime, int]:
    """Return `(YYYY-MM-DD, local_midnight_utc, local_hour)` for the device's timezone."""
    tz = _zone_or_utc(tz_name)
    local_dt = now_utc.astimezone(tz)
    midnight = local_dt.replace(hour=0, minute=0, second=0, microsecond=0)
    return local_dt.strftime("%Y-%m-%d"), midnight.astimezone(timezone.utc), local_dt.hour


def _contest_window_event(delta_seconds: float) -> Optional[NotificationEventType]:
    delta_min = delta_seconds / 60.0
    if 0 < delta_min <= 15:
        return "contest_10m"
    if 45 <= delta_min <= 75:
        return "contest_1h_register"
    if 23 * 60 <= delta_min <= 25 * 60:
        return "contest_24h"
    return None


def _ensure_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _device_to_response(dev: StoredDevice) -> DevicePreferencesResponse:
    allowed = [p for p in dev.platforms if p in {"codeforces", "leetcode", "codechef", "atcoder", "geeksforgeeks", "topcoder", "hackerrank"}]
    return DevicePreferencesResponse(
        token_registered=True,
        device_id=dev.device_id,
        timezone=dev.timezone,
        platforms=allowed,  # type: ignore[arg-type]
        quiet_start=dev.quiet_start,
        quiet_end=dev.quiet_end,
        tone=dev.tone,
        daily_cap=dev.daily_cap,
        topics=topics_for_platforms(allowed),
        updated_at=dev.updated_at,
    )


class NotificationService:
    def __init__(
        self,
        *,
        contests: ContestService,
        profiles: ProfileService,
        cache: CacheManager,
        repo: Optional[NotificationRepository | InMemoryNotificationRepository] = None,
        contest_repo: Optional[ContestCacheRepository] = None,
        sender: Optional[PushSender] = None,
        now_fn: Callable[[], datetime] = utcnow,
    ):
        self._contests = contests
        self._profiles = profiles
        self._cache = cache
        self._repo: NotificationRepository | InMemoryNotificationRepository = repo or InMemoryNotificationRepository()
        self._contest_repo = contest_repo
        self._sender: PushSender = sender or FirebasePushSender()
        self._now_fn = now_fn

    async def register_device(self, req: DeviceRegistrationRequest) -> DevicePreferencesResponse:
        tz = validate_timezone(req.timezone)
        qs = validate_hhmm(req.quiet_start, "quietStart")
        qe = validate_hhmm(req.quiet_end, "quietEnd")
        normalized = req.model_copy(update={"token": req.token.strip(), "timezone": tz, "quiet_start": qs, "quiet_end": qe})
        stored = await self._repo.upsert_device(normalized)
        if req.streak_active_today is not None:
            await self._store_streak_hint(stored, req.streak_active_today)
        return _device_to_response(stored)

    async def patch_preferences(self, req: DevicePreferencesPatchRequest) -> DevicePreferencesResponse:
        updates: Dict[str, Any] = {"token": req.token.strip()}
        if req.timezone is not None:
            updates["timezone"] = validate_timezone(req.timezone)
        if req.quiet_start is not None:
            updates["quiet_start"] = validate_hhmm(req.quiet_start, "quietStart")
        if req.quiet_end is not None:
            updates["quiet_end"] = validate_hhmm(req.quiet_end, "quietEnd")
        normalized = req.model_copy(update=updates)
        stored = await self._repo.patch_device(normalized)
        if stored is None:
            raise NotFoundError("Device token is not registered")
        if req.streak_active_today is not None:
            await self._store_streak_hint(stored, req.streak_active_today)
        return _device_to_response(stored)

    async def _store_streak_hint(self, dev: StoredDevice, active_today: bool) -> None:
        local_date, _, _ = local_day_bounds_utc(self._now_fn(), dev.timezone)
        ident = str(dev.id or dev.token)
        await self._cache.set_value(
            f"notif:streak_hint:{ident}:{local_date}",
            {"active": active_today},
            ttl=2 * 86400,
        )

    async def _is_deduped(self, dedupe_key: str) -> bool:
        cached = await self._cache.get_value(f"notif:dedupe:{dedupe_key}", ttl=7 * 86400)
        if cached is not None:
            return True
        return await self._repo.is_deduped(dedupe_key)

    async def _mark_deduped(self, dedupe_key: str) -> None:
        await self._cache.set_value(f"notif:dedupe:{dedupe_key}", True, ttl=7 * 86400)

    async def _consume_cached_delays(self) -> List[ContestDelay]:
        delays: List[ContestDelay] = []
        for pid in TOPIC_PLATFORMS:
            raw_list = await self._cache.get_value(f"contests:delays:{pid}", ttl=3600)
            if not isinstance(raw_list, list) or not raw_list:
                continue
            for item in raw_list:
                try:
                    c = Contest.model_validate(item["contest"])
                    prev_dt = _ensure_utc(datetime.fromisoformat(item["previous_start"]))
                    new_dt = _ensure_utc(datetime.fromisoformat(item["new_start"]))
                    delays.append(ContestDelay(contest=c, previous_start=prev_dt, new_start=new_dt))
                except Exception:
                    continue
            await self._cache.set_value(f"contests:delays:{pid}", [], ttl=3600)
        return delays

    async def dispatch_alerts(
        self,
        *,
        now: Optional[datetime] = None,
        force_dry_run: Optional[bool] = None,
    ) -> DispatchAlertsResponse:
        now_utc = _ensure_utc(now or self._now_fn())
        dry_run = force_dry_run if force_dry_run is not None else self._sender.dry_run_only
        decisions: List[DispatchDecision] = []

        # 1) Contest topic broadcasts + delay detection
        prev_starts: Dict[str, datetime] = {}
        if self._contest_repo is not None:
            try:
                prev_starts = await self._contest_repo.get_start_times()
            except Exception as exc:
                log.warning("Failed reading contest start snapshots: %r", exc)
        if not prev_starts:
            snap = await self._cache.get_value("contests:last_starts", ttl=7 * 86400)
            if isinstance(snap, dict):
                for cid, iso in snap.items():
                    try:
                        prev_starts[cid] = _ensure_utc(datetime.fromisoformat(str(iso)))
                    except Exception:
                        pass

        contests: List[Contest] = []
        try:
            res = await self._contests.upcoming(platforms=list(TOPIC_PLATFORMS), force=True)
            contests = res.contests
        except Exception as exc:
            log.warning("Contest refresh during dispatch_alerts failed: %r", exc)

        delays = await self._consume_cached_delays()
        seen_delay_ids = {d.contest.id for d in delays}
        next_starts: Dict[str, str] = {}
        for c in contests:
            new_start = _ensure_utc(c.start_time)
            next_starts[c.id] = new_start.isoformat()
            prev = prev_starts.get(c.id)
            if prev is not None and c.id not in seen_delay_ids and (new_start - prev).total_seconds() >= 60:
                delays.append(ContestDelay(contest=c, previous_start=prev, new_start=new_start))
        if next_starts:
            await self._cache.set_value("contests:last_starts", next_starts, ttl=7 * 86400)

        for d in delays:
            if d.contest.platform_id not in TOPIC_PLATFORMS:
                continue
            new_epoch = int(_ensure_utc(d.new_start).timestamp())
            dedupe_key = f"topic:contest_delayed:{d.contest.id}:{new_epoch}"
            title, body = render_notification(
                "contest_delayed",
                "spicy",
                seed=dedupe_key,
                platform_id=d.contest.platform_id,
                contest_name=d.contest.name,
                delay_minutes=d.delay_minutes,
                new_time=_ensure_utc(d.new_start).strftime("%H:%M UTC"),
            )
            decisions.append(
                await self._send_topic_alert(
                    dedupe_key=dedupe_key,
                    event_type="contest_delayed",
                    platform_id=d.contest.platform_id,
                    title=title,
                    body=body,
                    data={
                        "event": "contest_delayed",
                        "contestId": d.contest.id,
                        "platformId": d.contest.platform_id,
                        "route": "/contests",
                    },
                    dry_run=dry_run,
                    now_utc=now_utc,
                )
            )

        for c in contests:
            if c.platform_id not in TOPIC_PLATFORMS:
                continue
            delta_s = (_ensure_utc(c.start_time) - now_utc).total_seconds()
            event_type = _contest_window_event(delta_s)
            if event_type is None:
                continue
            dedupe_key = f"topic:{event_type}:{c.id}"
            title, body = render_notification(
                event_type,
                "spicy",
                seed=dedupe_key,
                platform_id=c.platform_id,
                contest_name=c.name,
                minutes=max(1, int(round(delta_s / 60))),
            )
            decisions.append(
                await self._send_topic_alert(
                    dedupe_key=dedupe_key,
                    event_type=event_type,
                    platform_id=c.platform_id,
                    title=title,
                    body=body,
                    data={
                        "event": event_type,
                        "contestId": c.id,
                        "platformId": c.platform_id,
                        "route": "/contests",
                    },
                    dry_run=dry_run,
                    now_utc=now_utc,
                )
            )

        # 2) Personalized alerts (rival overtakes + streak rescue)
        devices = await self._repo.list_devices()
        profile_cache: Dict[Tuple[str, str], Optional[int]] = {}
        for dev in devices:
            await self._evaluate_rival_overtakes(dev, decisions, profile_cache, dry_run=dry_run, now_utc=now_utc)
            await self._evaluate_streak_rescue(dev, decisions, dry_run=dry_run, now_utc=now_utc)

        sent_count = sum(1 for d in decisions if d.status in {"sent", "dry_run"})
        suppressed_count = sum(1 for d in decisions if d.status.startswith("suppressed_"))
        return DispatchAlertsResponse(
            dry_run=dry_run,
            checked_at=now_utc,
            sent_count=sent_count,
            suppressed_count=suppressed_count,
            decisions=decisions,
        )

    async def _send_topic_alert(
        self,
        *,
        dedupe_key: str,
        event_type: NotificationEventType,
        platform_id: str,
        title: str,
        body: str,
        data: Dict[str, str],
        dry_run: bool,
        now_utc: datetime,
    ) -> DispatchDecision:
        topic = topic_name(platform_id)
        if await self._is_deduped(dedupe_key):
            return DispatchDecision(
                dedupe_key=dedupe_key,
                event_type=event_type,
                channel="topic",
                target=topic,
                tone="spicy",
                title=title,
                body=body,
                status="suppressed_dedupe",
                reason="already_dispatched",
                data=data,
            )

        status: str = "dry_run" if dry_run else "sent"
        reason: Optional[str] = None
        if not dry_run:
            try:
                await self._sender.send_topic(topic, title, body, data)
            except Exception as exc:
                log.warning("FCM topic send failed (%s): %r", topic, exc)
                return DispatchDecision(
                    dedupe_key=dedupe_key,
                    event_type=event_type,
                    channel="topic",
                    target=topic,
                    tone="spicy",
                    title=title,
                    body=body,
                    status="failed",
                    reason=str(exc),
                    data=data,
                )

        inserted = await self._repo.record_log(
            dedupe_key,
            event_type,
            "topic",
            {"target": topic, "title": title, "data": data},
            sent_at=now_utc,
        )
        if not inserted:
            return DispatchDecision(
                dedupe_key=dedupe_key,
                event_type=event_type,
                channel="topic",
                target=topic,
                tone="spicy",
                title=title,
                body=body,
                status="suppressed_dedupe",
                reason="concurrent_dedupe",
                data=data,
            )
        await self._mark_deduped(dedupe_key)
        return DispatchDecision(
            dedupe_key=dedupe_key,
            event_type=event_type,
            channel="topic",
            target=topic,
            tone="spicy",
            title=title,
            body=body,
            status=status,  # type: ignore[arg-type]
            reason=reason,
            data=data,
        )

    async def _lookup_rating(
        self,
        platform_id: str,
        handle: str,
        cache: Dict[Tuple[str, str], Optional[int]],
    ) -> Optional[int]:
        key = (platform_id, handle.lower())
        if key in cache:
            return cache[key]
        try:
            prof = await self._profiles.profile(platform_id, handle)
            cache[key] = prof.rating
            return prof.rating
        except Exception as exc:
            log.debug("Profile lookup skipped for %s/%s during alerts: %r", platform_id, handle, exc)
            cache[key] = None
            return None

    async def _evaluate_rival_overtakes(
        self,
        dev: StoredDevice,
        decisions: List[DispatchDecision],
        profile_cache: Dict[Tuple[str, str], Optional[int]],
        *,
        dry_run: bool,
        now_utc: datetime,
    ) -> None:
        if not dev.rivals or not dev.handles:
            return
        handle_by_platform = {p: h for p, h in dev.handles}
        user_rating_by_platform: Dict[str, int] = {}

        for _, platform_id, rival_handle, last_rating in dev.rivals:
            user_handle = handle_by_platform.get(platform_id)
            if not user_handle:
                continue
            if platform_id not in user_rating_by_platform:
                ur = await self._lookup_rating(platform_id, user_handle, profile_cache)
                if ur is None or ur <= 0:
                    continue
                user_rating_by_platform[platform_id] = ur
            user_rating = user_rating_by_platform[platform_id]

            live_rating = await self._lookup_rating(platform_id, rival_handle, profile_cache)
            if live_rating is None or live_rating <= 0:
                continue

            if last_rating is None:
                await self._repo.update_rival_rating(dev.user_id, platform_id, rival_handle, live_rating)
                continue

            if last_rating <= user_rating < live_rating:
                dedupe_key = f"rival_overtake:{dev.id or dev.token}:{platform_id}:{rival_handle}:{live_rating}"
                title, body = render_notification(
                    "rival_overtake",
                    dev.tone,
                    seed=dedupe_key,
                    platform_id=platform_id,
                    rival=rival_handle,
                    rival_rating=live_rating,
                    user_rating=user_rating,
                    delta=live_rating - last_rating,
                )
                decision = await self._send_personal_alert(
                    dev=dev,
                    dedupe_key=dedupe_key,
                    event_type="rival_overtake",
                    title=title,
                    body=body,
                    data={
                        "event": "rival_overtake",
                        "platformId": platform_id,
                        "rivalHandle": rival_handle,
                        "route": "/rivals",
                    },
                    dry_run=dry_run,
                    now_utc=now_utc,
                )
                decisions.append(decision)
                if decision.status in {"sent", "dry_run"}:
                    await self._repo.update_rival_rating(dev.user_id, platform_id, rival_handle, live_rating)
            elif live_rating != last_rating:
                await self._repo.update_rival_rating(dev.user_id, platform_id, rival_handle, live_rating)

    async def _evaluate_streak_rescue(
        self,
        dev: StoredDevice,
        decisions: List[DispatchDecision],
        *,
        dry_run: bool,
        now_utc: datetime,
    ) -> None:
        local_date, _, local_hour = local_day_bounds_utc(now_utc, dev.timezone)
        if local_hour < 19:
            return

        ident = str(dev.id or dev.token)
        hint = await self._cache.get_value(f"notif:streak_hint:{ident}:{local_date}", ttl=2 * 86400)
        solved_today: Optional[bool] = hint.get("active") if isinstance(hint, dict) and "active" in hint else None

        if solved_today is None and dev.handles:
            solved_today = False
            for pid, handle in dev.handles:
                try:
                    act = await self._profiles.activity(pid, handle, tz_offset_minutes=0, limit=30)
                    if act.days.get(local_date, 0) > 0:
                        solved_today = True
                        break
                except Exception:
                    continue

        if solved_today is not False:
            return

        dedupe_key = f"streak_rescue:{ident}:{local_date}"
        title, body = render_notification(
            "streak_rescue",
            dev.tone,
            seed=dedupe_key,
            streak=1,
        )
        decisions.append(
            await self._send_personal_alert(
                dev=dev,
                dedupe_key=dedupe_key,
                event_type="streak_rescue",
                title=title,
                body=body,
                data={"event": "streak_rescue", "route": "/"},
                dry_run=dry_run,
                now_utc=now_utc,
            )
        )

    async def _send_personal_alert(
        self,
        *,
        dev: StoredDevice,
        dedupe_key: str,
        event_type: NotificationEventType,
        title: str,
        body: str,
        data: Dict[str, str],
        dry_run: bool,
        now_utc: datetime,
    ) -> DispatchDecision:
        if await self._is_deduped(dedupe_key):
            return DispatchDecision(
                dedupe_key=dedupe_key,
                event_type=event_type,
                channel="token",
                target=dev.token,
                tone=dev.tone,
                title=title,
                body=body,
                status="suppressed_dedupe",
                reason="already_dispatched",
                data=data,
            )

        if is_in_quiet_hours(now_utc, dev.timezone, dev.quiet_start, dev.quiet_end):
            return DispatchDecision(
                dedupe_key=dedupe_key,
                event_type=event_type,
                channel="token",
                target=dev.token,
                tone=dev.tone,
                title=title,
                body=body,
                status="suppressed_quiet_hours",
                reason=f"quiet_hours:{dev.timezone}:{dev.quiet_start}-{dev.quiet_end}",
                data=data,
            )

        _, midnight_utc, _ = local_day_bounds_utc(now_utc, dev.timezone)
        sent_today = await self._repo.count_sent_since(dev.id, midnight_utc)
        if sent_today >= dev.daily_cap:
            return DispatchDecision(
                dedupe_key=dedupe_key,
                event_type=event_type,
                channel="token",
                target=dev.token,
                tone=dev.tone,
                title=title,
                body=body,
                status="suppressed_daily_cap",
                reason=f"daily_cap:{sent_today}/{dev.daily_cap}",
                data=data,
            )

        status: str = "dry_run" if dry_run else "sent"
        if not dry_run:
            try:
                await self._sender.send_token(dev.token, title, body, data)
            except Exception as exc:
                log.warning("FCM token send failed: %r", exc)
                return DispatchDecision(
                    dedupe_key=dedupe_key,
                    event_type=event_type,
                    channel="token",
                    target=dev.token,
                    tone=dev.tone,
                    title=title,
                    body=body,
                    status="failed",
                    reason=str(exc),
                    data=data,
                )

        inserted = await self._repo.record_log(
            dedupe_key,
            event_type,
            "token",
            {"title": title, "data": data},
            device_token_id=dev.id,
            user_id=dev.user_id,
            sent_at=now_utc,
        )
        if not inserted:
            return DispatchDecision(
                dedupe_key=dedupe_key,
                event_type=event_type,
                channel="token",
                target=dev.token,
                tone=dev.tone,
                title=title,
                body=body,
                status="suppressed_dedupe",
                reason="concurrent_dedupe",
                data=data,
            )
        await self._mark_deduped(dedupe_key)
        return DispatchDecision(
            dedupe_key=dedupe_key,
            event_type=event_type,
            channel="token",
            target=dev.token,
            tone=dev.tone,
            title=title,
            body=body,
            status=status,  # type: ignore[arg-type]
            reason=None,
            data=data,
        )
