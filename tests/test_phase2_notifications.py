import os
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Optional

from fastapi.testclient import TestClient

from app.config import get_settings
from app.core.cache import CacheManager
from app.db import ContestCacheRepository, Database, NotificationRepository, bootstrap_schema
from app.providers.base import PlatformProvider
from app.schemas.models import (
    ActivityResponse,
    Contest,
    DevicePreferencesPatchRequest,
    DeviceRegistrationRequest,
    HandleSyncItem,
    NotificationEventType,
    RivalSyncItem,
    UnifiedProfile,
)
from app.services.contest_service import ContestService
from app.services.notification_service import render_notification
from app.services.notification_service import NotificationService, is_in_quiet_hours
from app.services.profile_service import ProfileService


class _NotifStubProvider(PlatformProvider):
    def __init__(self, pid: str):
        super().__init__(None)  # type: ignore[arg-type]
        self.platform_id = pid
        self.contests: List[Contest] = []
        self.profiles: Dict[str, UnifiedProfile] = {}
        self.activity_days: Dict[str, Dict[str, int]] = {}

    async def profile(self, handle: str) -> UnifiedProfile:
        return self.profiles[handle]

    async def upcoming_contests(self) -> List[Contest]:
        return list(self.contests)

    async def activity(self, handle: str, tz_offset_minutes: int = 0, limit: int = 500) -> Dict[str, int]:
        return self.activity_days.get(handle, {})


def _make_contest(pid: str, ext_id: str, name: str, start: datetime) -> Contest:
    return Contest(
        id=f"{pid}:{ext_id}",
        external_id=ext_id,
        platform_id=pid,  # type: ignore[arg-type]
        name=name,
        start_time=start,
        end_time=start + timedelta(hours=2),
        duration_seconds=7200,
        url=f"https://example.com/{pid}/{ext_id}",
        is_rated=True,
        phase="upcoming",
    )


def _make_profile(pid: str, handle: str, rating: int) -> UnifiedProfile:
    return UnifiedProfile(
        id=f"{pid}:{handle}",
        platform_id=pid,  # type: ignore[arg-type]
        username=handle,
        rating=rating,
        max_rating=rating,
        problems_solved=100,
        last_updated=datetime.now(timezone.utc),
    )


class Phase2NotificationTests(unittest.IsolatedAsyncioTestCase):
    def test_templates_renders_all_events_and_tones(self) -> None:
        events: List[NotificationEventType] = [
            "contest_24h",
            "contest_1h_register",
            "contest_10m",
            "contest_delayed",
            "rival_overtake",
            "streak_rescue",
        ]
        for ev in events:
            for tone in ("spicy", "professional"):
                title, body = render_notification(
                    ev,
                    tone,  # type: ignore[arg-type]
                    platform_id="codeforces",
                    contest_name="Round #999",
                    minutes=10,
                    delay_minutes=20,
                    new_time="15:20 UTC",
                    rival="tourist",
                    rival_rating=3800,
                    user_rating=2100,
                    delta=45,
                    streak=7,
                )
                self.assertTrue(title)
                self.assertTrue(body)
                self.assertNotIn("{", title)
                self.assertNotIn("{", body)

    def test_quiet_hours_timezone_wrapping(self) -> None:
        # 2026-12-05 18:00 UTC == 23:30 IST (Asia/Kolkata, UTC+5:30)
        now_utc = datetime(2026, 12, 5, 18, 0, tzinfo=timezone.utc)
        self.assertTrue(is_in_quiet_hours(now_utc, "Asia/Kolkata", "23:00", "07:00"))
        self.assertFalse(is_in_quiet_hours(now_utc, "UTC", "23:00", "07:00"))
        # Same-day quiet window
        self.assertTrue(is_in_quiet_hours(now_utc, "UTC", "17:00", "19:00"))
        self.assertFalse(is_in_quiet_hours(now_utc, "UTC", "19:00", "21:00"))

    async def test_topic_alerts_dedupe_and_live_delay_detection(self) -> None:
        now = datetime(2026, 12, 5, 12, 0, tzinfo=timezone.utc)
        cf = _NotifStubProvider("codeforces")
        lc = _NotifStubProvider("leetcode")
        cc = _NotifStubProvider("codechef")
        ac = _NotifStubProvider("atcoder")
        cf.contests = [
            _make_contest("codeforces", "101", "Div 2 Round 101", now + timedelta(minutes=10)),
            _make_contest("codeforces", "102", "Div 1 Round 102", now + timedelta(hours=1)),
        ]
        lc.contests = [
            _make_contest("leetcode", "450", "Weekly Contest 450", now + timedelta(hours=24)),
        ]

        providers = {"codeforces": cf, "leetcode": lc, "codechef": cc, "atcoder": ac}
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            cache = CacheManager()
            contest_repo = ContestCacheRepository(db)
            notif_repo = NotificationRepository(db)
            profiles_svc = ProfileService(providers, cache)
            contests_svc = ContestService(providers, cache, ttl=900, repo=contest_repo, now_fn=lambda: now)
            notif_svc = NotificationService(
                contests=contests_svc,
                profiles=profiles_svc,
                cache=cache,
                repo=notif_repo,
                contest_repo=contest_repo,
                now_fn=lambda: now,
            )

            first = await notif_svc.dispatch_alerts(now=now)
            self.assertTrue(first.dry_run)
            self.assertEqual(first.sent_count, 3)
            events = {d.event_type: d for d in first.decisions}
            self.assertEqual(events["contest_10m"].target, "alerts_codeforces")
            self.assertEqual(events["contest_1h_register"].target, "alerts_codeforces")
            self.assertEqual(events["contest_24h"].target, "alerts_leetcode")

            # Second run must deduplicate cleanly
            second = await notif_svc.dispatch_alerts(now=now)
            self.assertEqual(second.sent_count, 0)
            self.assertEqual(second.suppressed_count, 3)
            self.assertTrue(all(d.status == "suppressed_dedupe" for d in second.decisions))

            # Shift Div 2 Round 101 start_time forward by +30m -> triggers contest_delayed immediately
            cf.contests[0] = _make_contest(
                "codeforces",
                "101",
                "Div 2 Round 101",
                now + timedelta(minutes=40),
            )
            delayed = await notif_svc.dispatch_alerts(now=now)
            delay_decisions = [d for d in delayed.decisions if d.event_type == "contest_delayed"]
            self.assertEqual(len(delay_decisions), 1)
            self.assertEqual(delay_decisions[0].status, "dry_run")
            self.assertIn("+30m", delay_decisions[0].body)

            from unittest.mock import AsyncMock
            sender = AsyncMock()
            sender.send_topic.side_effect = [OSError("offline"), "message-id"]
            notif_svc._sender = sender
            cf.contests = [_make_contest("codeforces", "103", "Round 103", now + timedelta(minutes=10))]
            failed = await notif_svc.dispatch_alerts(now=now, force_dry_run=False)
            self.assertIn("failed", [d.status for d in failed.decisions])
            retry = await notif_svc.dispatch_alerts(now=now, force_dry_run=False)
            self.assertEqual(retry.sent_count, 1)
            self.assertEqual(sender.send_topic.await_count, 2)
            self.assertEqual(sender.send_topic.await_args.args[3]["contestId"], "codeforces:103")
        finally:
            await db.dispose()

    async def test_personalized_overtake_streak_quiet_hours_and_daily_cap(self) -> None:
        # 14:30 UTC == 20:00 IST (evening streak check window, outside 23:00-07:00 quiet hours)
        now = datetime(2026, 12, 5, 14, 30, tzinfo=timezone.utc)
        cf = _NotifStubProvider("codeforces")
        cf.profiles["me"] = _make_profile("codeforces", "me", 1500)
        cf.profiles["rival1"] = _make_profile("codeforces", "rival1", 1560)
        cf.profiles["rival2"] = _make_profile("codeforces", "rival2", 1580)
        cf.profiles["rival3"] = _make_profile("codeforces", "rival3", 1590)
        cf.activity_days["me"] = {"2026-12-04": 2}  # not solved on 2026-12-05

        providers = {
            "codeforces": cf,
            "leetcode": _NotifStubProvider("leetcode"),
            "codechef": _NotifStubProvider("codechef"),
            "atcoder": _NotifStubProvider("atcoder"),
        }
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            cache = CacheManager()
            contest_repo = ContestCacheRepository(db)
            notif_repo = NotificationRepository(db)
            notif_svc = NotificationService(
                contests=ContestService(providers, cache, ttl=900, repo=contest_repo, now_fn=lambda: now),
                profiles=ProfileService(providers, cache),
                cache=cache,
                repo=notif_repo,
                contest_repo=contest_repo,
                now_fn=lambda: now,
            )

            await notif_svc.register_device(
                DeviceRegistrationRequest(
                    token="fcm-dev-1",
                    device_id="device-abc",
                    timezone="Asia/Kolkata",
                    platforms=["codeforces"],
                    quiet_start="23:00",
                    quiet_end="07:00",
                    tone="spicy",
                    daily_cap=2,
                    handles=[HandleSyncItem(platform_id="codeforces", handle="me")],
                    rivals=[
                        RivalSyncItem(platform_id="codeforces", handle="rival1", last_rating=1480),
                        RivalSyncItem(platform_id="codeforces", handle="rival2", last_rating=1490),
                        RivalSyncItem(platform_id="codeforces", handle="rival3", last_rating=1495),
                    ],
                )
            )

            # With daily_cap=2 and 3 overtakes + 1 streak rescue, max 2 should send and remaining capped
            res = await notif_svc.dispatch_alerts(now=now)
            sent = [d for d in res.decisions if d.status == "dry_run"]
            capped = [d for d in res.decisions if d.status == "suppressed_daily_cap"]
            self.assertEqual(len(sent), 2)
            self.assertEqual(len(capped), 2)

            # Update quiet hours so 20:00 IST falls inside quiet hours, raise cap, add new overtake
            await notif_svc.patch_preferences(
                DevicePreferencesPatchRequest(
                    token="fcm-dev-1",
                    quiet_start="19:00",
                    quiet_end="22:00",
                    daily_cap=10,
                )
            )
            cf.profiles["rival1"] = _make_profile("codeforces", "rival1", 1620)
            quiet_res = await notif_svc.dispatch_alerts(now=now)
            self.assertTrue(any(d.status == "suppressed_quiet_hours" for d in quiet_res.decisions))
        finally:
            await db.dispose()

    def test_api_endpoints_and_cron_secret_auth(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            db_path = os.path.join(tmpdir, "test_notif.db")
            old_env = {k: os.environ.get(k) for k in ("INTERNAL_CRON_SECRET", "CPT_LOCAL_SQLITE_URL", "FIREBASE_CREDENTIALS_JSON")}
            os.environ["INTERNAL_CRON_SECRET"] = "top-secret-cron-token"
            os.environ["CPT_LOCAL_SQLITE_URL"] = f"sqlite+aiosqlite:///{db_path}"
            os.environ["FIREBASE_CREDENTIALS_JSON"] = ""
            get_settings.cache_clear()
            try:
                from app.main import app

                with TestClient(app) as client:
                    reg = client.post(
                        "/api/v1/notifications/register-device",
                        json={
                            "token": "fcm-test-token-1",
                            "deviceId": "dev-1",
                            "timezone": "Asia/Kolkata",
                            "platforms": ["codeforces", "leetcode"],
                            "quietStart": "23:00",
                            "quietEnd": "07:00",
                            "tone": "spicy",
                            "dailyCap": 3,
                        },
                    )
                    self.assertEqual(reg.status_code, 200)
                    body = reg.json()
                    self.assertEqual(body["tone"], "spicy")
                    self.assertEqual(body["topics"], ["alerts_codeforces", "alerts_leetcode"])

                    bad_tz = client.post(
                        "/api/v1/notifications/register-device",
                        json={"token": "fcm-test-token-2", "timezone": "Mars/Olympus"},
                    )
                    self.assertEqual(bad_tz.status_code, 422)

                    patched = client.patch(
                        "/api/v1/notifications/preferences",
                        json={"token": "fcm-test-token-1", "tone": "professional", "dailyCap": 4},
                    )
                    self.assertEqual(patched.status_code, 200)
                    self.assertEqual(patched.json()["tone"], "professional")
                    self.assertEqual(patched.json()["dailyCap"], 4)

                    no_secret = client.post("/internal/jobs/dispatch-alerts")
                    self.assertEqual(no_secret.status_code, 401)

                    wrong_secret = client.post(
                        "/internal/jobs/dispatch-alerts",
                        headers={"X-Cron-Secret": "wrong"},
                    )
                    self.assertEqual(wrong_secret.status_code, 401)

                    # Force empty contest providers cleanly via app services stub
                    svc = app.state.services
                    svc.contests._providers = {}
                    ok_secret = client.post(
                        "/internal/jobs/dispatch-alerts",
                        headers={"X-Cron-Secret": "top-secret-cron-token"},
                    )
                    self.assertEqual(ok_secret.status_code, 200)
                    self.assertTrue(ok_secret.json()["dryRun"])
            finally:
                for k, v in old_env.items():
                    if v is None:
                        os.environ.pop(k, None)
                    else:
                        os.environ[k] = v
                get_settings.cache_clear()
