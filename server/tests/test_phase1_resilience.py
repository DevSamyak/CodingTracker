import asyncio
import json
import unittest
from datetime import datetime, timedelta, timezone
from typing import Dict, Optional

import httpx
from fastapi.testclient import TestClient

from app.core.cache import CacheStore
from app.core.errors import NotFoundError, RateLimitError, UpstreamError, UpstreamHTTPError
from app.core.httpx_client import HttpxClient
from app.db import Database, bootstrap_schema
from app.providers.base import PlatformProvider
from app.schemas.models import BatchItem, Contest
from app.services.contest_service import ContestService
from app.services.profile_service import ProfileService


class _StubProvider(PlatformProvider):
    def __init__(self, pid: str, *, fail: Optional[BaseException] = None, delay: float = 0.0):
        super().__init__(None)  # type: ignore[arg-type]
        self.platform_id = pid
        self.fail = fail
        self.delay = delay
        self.calls = 0
        self.contests: list[Contest] = []

    async def profile(self, handle: str):
        self.calls += 1
        if self.delay:
            await asyncio.sleep(self.delay)
        if self.fail:
            raise self.fail
        if handle == "missing":
            raise NotFoundError("not found")
        return self.make_profile(handle, rating=1800, max_rating=1850)

    async def upcoming_contests(self):
        self.calls += 1
        if self.delay:
            await asyncio.sleep(self.delay)
        if self.fail:
            raise self.fail
        return self.contests


class CacheResilienceTests(unittest.IsolatedAsyncioTestCase):
    async def test_db_backed_cache_persists_across_instances_and_falls_back_on_error(self):
        now = [datetime(2026, 12, 5, 12, 0, tzinfo=timezone.utc)]
        db = Database("sqlite+aiosqlite:///:memory:")
        await bootstrap_schema(db.engine)
        calls = 0

        async def factory():
            nonlocal calls
            calls += 1
            return {"rating": 2100}

        cache_writer = CacheStore(db=db, now_fn=lambda: now[0])
        res1 = await cache_writer.get_or_fetch("profile:cf:tourist", 1800, factory)
        self.assertEqual(res1.value["rating"], 2100)
        self.assertEqual(calls, 1)

        # Fresh CacheStore reading the same DB serves cached value without upstream fetch
        cache_reader = CacheStore(db=db, now_fn=lambda: now[0])
        res2 = await cache_reader.get_or_fetch("profile:cf:tourist", 1800, factory)
        self.assertEqual(res2.value["rating"], 2100)
        self.assertFalse(res2.stale)
        self.assertEqual(calls, 1)

        # Past TTL and failing factory -> serves stale copy without caching failure
        now[0] = now[0] + timedelta(seconds=2000)

        async def failing():
            raise UpstreamError("CF 503")

        res3 = await cache_reader.get_or_fetch("profile:cf:tourist", 1800, failing)
        self.assertEqual(res3.value["rating"], 2100)
        self.assertTrue(res3.stale)

        await db.dispose()


class HttpRetryAndThrottleTests(unittest.IsolatedAsyncioTestCase):
    async def test_retries_twice_on_429_and_5xx_with_exponential_backoff(self):
        backoff_sleeps: list[float] = []

        async def record_backoff(dt: float):
            backoff_sleeps.append(dt)

        client = HttpxClient(codeforces_interval=0.0, retry_sleep=record_backoff)
        responses = [
            httpx.Response(429, text="rate limited"),
            httpx.Response(502, text="bad gateway"),
            httpx.Response(200, json={"ok": True}),
        ]

        async def fake_request(method, url, **kwargs):
            return responses.pop(0)

        client._client.request = fake_request  # type: ignore[method-assign]
        res = await client.get_json("https://leetcode.com/graphql")
        self.assertEqual(res, {"ok": True})
        self.assertEqual(backoff_sleeps, [0.5, 1.0])

        # 3 consecutive 502s exhaust initial attempt + 2 retries and raise UpstreamHTTPError
        fail_responses = [
            httpx.Response(502, text="err1"),
            httpx.Response(502, text="err2"),
            httpx.Response(502, text="err3"),
        ]
        client._client.request = lambda m, u, **kw: asyncio.sleep(0, result=fail_responses.pop(0))  # type: ignore[method-assign]
        with self.assertRaises(UpstreamHTTPError):
            await client.get_json("https://leetcode.com/graphql")
        await client.aclose()

    async def test_404_fails_immediately_without_retrying(self):
        calls = 0
        backoff_sleeps: list[float] = []

        async def record_backoff(dt: float):
            backoff_sleeps.append(dt)

        client = HttpxClient(codeforces_interval=0.0, retry_sleep=record_backoff)

        async def fake_request(method, url, **kwargs):
            nonlocal calls
            calls += 1
            return httpx.Response(404, text="not found")

        client._client.request = fake_request  # type: ignore[method-assign]
        with self.assertRaises(UpstreamHTTPError) as ctx:
            await client.get_json("https://codeforces.com/api/user.info")
        self.assertEqual(ctx.exception.status, 404)
        self.assertEqual(calls, 1)
        self.assertEqual(backoff_sleeps, [])
        await client.aclose()

    async def test_codeforces_politeness_delay_only_applies_to_codeforces(self):
        now = [0.0]
        sleeps: list[float] = []

        async def fake_sleep(dt: float):
            sleeps.append(dt)
            now[0] += dt

        client = HttpxClient(codeforces_interval=2.0, clock=lambda: now[0], sleep=fake_sleep)

        async def fake_request(method, url, **kwargs):
            return httpx.Response(200, json={"status": "OK"})

        client._client.request = fake_request  # type: ignore[method-assign]
        await client.get_json("https://codeforces.com/api/user.info")
        await client.get_json("https://codeforces.com/api/user.rating")
        await client.get_json("https://leetcode.com/graphql")
        self.assertEqual(sleeps, [2.0])
        await client.aclose()


class PartialSuccessAndDbFallbackTests(unittest.IsolatedAsyncioTestCase):
    async def test_partial_success_batch_aggregation(self):
        db = Database("sqlite+aiosqlite:///:memory:")
        await bootstrap_schema(db.engine)
        try:
            cf = _StubProvider("codeforces")
            cc = _StubProvider("codechef", fail=UpstreamError("codechef unavailable"))
            svc = ProfileService({"codeforces": cf, "codechef": cc}, CacheStore(db))

            resp = await svc.batch_response([
                BatchItem(platform_id="codeforces", handle="tourist"),
                BatchItem(platform_id="codechef", handle="gennady"),
            ])
            self.assertIsNotNone(resp.results[0].profile)
            self.assertIsNone(resp.results[1].profile)
            self.assertIn("unavailable", resp.results[1].error or "")
            self.assertEqual(resp.degraded_providers, ["codechef"])
            self.assertIsNotNone(resp.synced_at)
        finally:
            await db.dispose()

    async def test_contest_ttl_expiry_and_stale_cache_fallback(self):
        t0 = datetime(2026, 12, 5, 12, 0, tzinfo=timezone.utc)
        now = [t0]
        db = Database("sqlite+aiosqlite:///:memory:")
        await bootstrap_schema(db.engine)

        soon_contest = Contest(
            id="codeforces:999",
            external_id="999",
            platform_id="codeforces",
            name="Codeforces Round 999",
            start_time=now[0] + timedelta(minutes=30),
            end_time=now[0] + timedelta(minutes=150),
            duration_seconds=7200,
            url="https://codeforces.com/contest/999",
            phase="upcoming",
        )
        short_contest = Contest(
            id="codeforces:998",
            external_id="998",
            platform_id="codeforces",
            name="Codeforces Sprint 998",
            start_time=now[0] + timedelta(minutes=5),
            end_time=now[0] + timedelta(minutes=10),
            duration_seconds=300,
            url="https://codeforces.com/contest/998",
            phase="upcoming",
        )
        cf = _StubProvider("codeforces")
        cf.contests = [short_contest, soon_contest]
        ac = _StubProvider("atcoder", fail=UpstreamError("AtCoder down"))

        cache = CacheStore(db=db, now_fn=lambda: now[0])
        svc = ContestService(
            {"codeforces": cf, "atcoder": ac},
            cache,
            ttl=900,
            now_fn=lambda: now[0],
        )

        # First fetch succeeds for CF (persisted to CacheStore) and degrades AC
        res1 = await svc.upcoming(["codeforces", "atcoder"])
        self.assertEqual([c.id for c in res1.contests], ["codeforces:998", "codeforces:999"])
        self.assertEqual(res1.degraded_providers, ["atcoder"])
        self.assertFalse(res1.stale)

        # Advance 16 minutes (> 15m TTL) and make CF fail -> serves cached entry marked stale,
        # emits a warning for codeforces, keeps original sync time, and drops finished contests.
        now[0] = now[0] + timedelta(minutes=16)
        cf.fail = UpstreamError("CF 503")
        res2 = await svc.upcoming(["codeforces"])
        self.assertEqual([c.id for c in res2.contests], ["codeforces:999"])
        self.assertTrue(res2.stale)
        self.assertEqual(res2.degraded_providers, ["codeforces"])
        self.assertEqual(len(res2.warnings), 1)
        self.assertEqual(res2.warnings[0].platform_id, "codeforces")
        self.assertIn("cached contests", res2.warnings[0].message.lower())
        self.assertEqual(res2.synced_at, t0)

        await db.dispose()


class GracefulLocalBootTests(unittest.TestCase):
    def test_fastapi_boots_cleanly_without_cloud_env_vars(self):
        import os
        import tempfile

        from app.config import get_settings
        from app.main import app

        with tempfile.TemporaryDirectory() as tmpdir:
            prev_db = os.environ.get("DATABASE_URL")
            os.environ["DATABASE_URL"] = f"sqlite+aiosqlite:///{tmpdir}/boot_test.db"
            get_settings.cache_clear()
            try:
                with TestClient(app) as client:
                    resp = client.get("/health")
                    self.assertEqual(resp.status_code, 200)
                    body = resp.json()
                    self.assertEqual(body["status"], "ok")
                    self.assertTrue(body["database"])
                    self.assertNotIn("redis", body)
            finally:
                if prev_db is None:
                    os.environ.pop("DATABASE_URL", None)
                else:
                    os.environ["DATABASE_URL"] = prev_db
                get_settings.cache_clear()

    def test_lifespan_falls_back_to_local_sqlite_when_database_url_fails(self):
        import os
        import tempfile

        from app.config import get_settings
        from app.main import app

        with tempfile.TemporaryDirectory() as tmpdir:
            prev_db = os.environ.get("DATABASE_URL")
            prev_local = os.environ.get("CPT_LOCAL_SQLITE_URL")
            os.environ["DATABASE_URL"] = f"sqlite+aiosqlite:///{tmpdir}/missing_dir/unreachable.db"
            os.environ["CPT_LOCAL_SQLITE_URL"] = f"sqlite+aiosqlite:///{tmpdir}/fallback.db"
            get_settings.cache_clear()
            try:
                with self.assertLogs("app.main", level="WARNING") as logs:
                    with TestClient(app) as client:
                        resp = client.get("/health")
                        self.assertEqual(resp.status_code, 200)
                        self.assertEqual(resp.json(), {"status": "ok", "database": True})
                        self.assertTrue(os.path.exists(f"{tmpdir}/fallback.db"))
                self.assertTrue(any("falling back to local sqlite" in msg.lower() for msg in logs.output))
            finally:
                for key, prev in (("DATABASE_URL", prev_db), ("CPT_LOCAL_SQLITE_URL", prev_local)):
                    if prev is None:
                        os.environ.pop(key, None)
                    else:
                        os.environ[key] = prev
                get_settings.cache_clear()

    def test_lifespan_raises_when_local_sqlite_fallback_also_fails(self):
        import os
        import tempfile

        from app.config import get_settings
        from app.main import app

        with tempfile.TemporaryDirectory() as tmpdir:
            prev_db = os.environ.get("DATABASE_URL")
            prev_local = os.environ.get("CPT_LOCAL_SQLITE_URL")
            bad_url = f"sqlite+aiosqlite:///{tmpdir}/missing_dir/unreachable.db"
            os.environ["DATABASE_URL"] = bad_url
            os.environ["CPT_LOCAL_SQLITE_URL"] = bad_url
            get_settings.cache_clear()
            try:
                with self.assertRaises(Exception):
                    with TestClient(app):
                        pass
            finally:
                for key, prev in (("DATABASE_URL", prev_db), ("CPT_LOCAL_SQLITE_URL", prev_local)):
                    if prev is None:
                        os.environ.pop(key, None)
                    else:
                        os.environ[key] = prev
                get_settings.cache_clear()


if __name__ == "__main__":
    unittest.main()
