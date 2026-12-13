import asyncio
import json
import unittest
from datetime import datetime, timedelta, timezone
from typing import Dict, Optional

import httpx
from fastapi.testclient import TestClient

from app.core.cache import CacheManager
from app.core.errors import NotFoundError, UpstreamError
from app.core.httpx_client import HttpxClient
from app.db import ContestCacheRepository, Database, bootstrap_schema
from app.providers.base import PlatformProvider
from app.schemas.models import BatchItem, Contest
from app.services.contest_service import ContestService
from app.services.profile_service import ProfileService


from tests.fakes import FakeRedisBackend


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
    async def test_redis_failure_uses_provider_and_persistent_snapshot(self):
        redis = FakeRedisBackend()
        async def offline(*args):
            raise OSError()
        redis.get = redis.set = offline
        db = Database("sqlite+aiosqlite:///:memory:")
        await bootstrap_schema(db.engine)
        self.addAsyncCleanup(db.dispose)
        provider = _StubProvider("codeforces")
        service = ProfileService({"codeforces": provider}, CacheManager(redis), db=db)
        await service.profile("codeforces", "tourist")
        provider.fail = UpstreamError("offline")
        self.assertTrue((await service.profile("codeforces", "tourist")).stale)


class RetryTests(unittest.IsolatedAsyncioTestCase):
    async def test_transient_failures_and_permanent_status(self):
        from unittest.mock import AsyncMock, patch
        from app.core.errors import UpstreamHTTPError

        client = HttpxClient()
        self.addAsyncCleanup(client.aclose)
        request = AsyncMock(side_effect=[
            httpx.ReadTimeout("timeout"), httpx.Response(429), httpx.Response(200, json={}),
            httpx.Response(404), httpx.Response(503), httpx.Response(503), httpx.Response(503),
        ])
        with patch.object(client._client, "request", request), patch("asyncio.sleep", new_callable=AsyncMock):
            self.assertEqual(await client.get_json("https://example.org"), {})
            for status, calls in [(404, 4), (503, 7)]:
                with self.assertRaises(UpstreamHTTPError) as error:
                    await client.get_json("https://example.org")
                self.assertEqual(error.exception.status, status)
                self.assertEqual(request.await_count, calls)


class PartialSuccessAndDbFallbackTests(unittest.IsolatedAsyncioTestCase):
    async def test_partial_success_batch_aggregation(self):
        cf = _StubProvider("codeforces")
        cc = _StubProvider("codechef", fail=UpstreamError("codechef timed out"))
        svc = ProfileService({"codeforces": cf, "codechef": cc}, CacheManager())

        resp = await svc.batch_response([
            BatchItem(platform_id="codeforces", handle="tourist"),
            BatchItem(platform_id="codechef", handle="gennady"),
        ])
        self.assertIsNotNone(resp.results[0].profile)
        self.assertIsNone(resp.results[1].profile)
        self.assertIn("timed out", resp.results[1].error or "")
        self.assertEqual(resp.degraded_providers, ["codechef"])
        self.assertIsNotNone(resp.synced_at)

    async def test_contest_dynamic_ttl_near_start_and_db_fallback(self):
        now = [datetime(2026, 12, 5, 12, 0, tzinfo=timezone.utc)]
        db = Database("sqlite+aiosqlite:///:memory:")
        await bootstrap_schema(db.engine)
        repo = ContestCacheRepository(db)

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
        cf = _StubProvider("codeforces")
        cf.contests = [soon_contest]
        ac = _StubProvider("atcoder", fail=UpstreamError("AtCoder down"))

        cache = CacheManager(FakeRedisBackend())
        svc = ContestService(
            {"codeforces": cf, "atcoder": ac},
            cache,
            ttl=900,
            near_soft_ttl=300,
            repo=repo,
            now_fn=lambda: now[0],
        )

        # First fetch succeeds for CF (persisted to DB) and degrades AC
        res1 = await svc.upcoming(["codeforces", "atcoder"])
        self.assertEqual(len(res1.contests), 1)
        self.assertEqual(res1.degraded_providers, ["atcoder"])
        self.assertFalse(res1.stale)

        self.assertEqual(cache.redis.ttl, 300)
        self.assertEqual((await svc.upcoming(["codeforces"])).contests, res1.contests)
        self.assertEqual(cf.calls, 1)
        await cache.delete("contests:codeforces")
        cf.fail = UpstreamError("CF 503")
        res3 = await svc.upcoming(["codeforces"])
        self.assertEqual(len(res3.contests), 1)
        self.assertEqual(res3.contests[0].id, "codeforces:999")
        self.assertTrue(res3.stale)
        self.assertEqual(res3.degraded_providers, ["codeforces"])

        await cache.aclose()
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
                    for response in (
                        client.get("/api/v1/profiles/unsupported/user"),
                        client.get("/api/v1/contests?platforms=codeforces,unsupported"),
                        client.post("/api/v1/profiles/batch", json={"items": [{"platformId": "unsupported", "handle": "user"}]}),
                    ):
                        self.assertEqual(response.status_code, 400)
                        self.assertIn("Unsupported platform", response.json()["error"]["message"])
                    svc = app.state.services
                    svc.cache.redis = FakeRedisBackend()
                    provider = _StubProvider("codeforces")
                    svc.profiles._providers["codeforces"] = provider
                    for url in ("/api/v1/profiles/codeforces/user", "/api/v1/contests?platforms=codeforces"):
                        first = client.get(url)
                        self.assertEqual(first.status_code, 200)
                        expected, actual = first.json(), client.get(url).json()
                        # fetchedAt is request-specific, syncedAt identifies the cached data.
                        expected.pop("fetchedAt", None)
                        actual.pop("fetchedAt", None)
                        self.assertEqual(expected, actual)
                    self.assertEqual(provider.calls, 2)
                    resp = client.get("/health")
                    self.assertEqual(resp.status_code, 200)
                    body = resp.json()
                    self.assertEqual(body["status"], "ok")
                    self.assertTrue(body["database"])
                    self.assertIn("redis", body)
            finally:
                if prev_db is None:
                    os.environ.pop("DATABASE_URL", None)
                else:
                    os.environ["DATABASE_URL"] = prev_db
                get_settings.cache_clear()


if __name__ == "__main__":
    unittest.main()
