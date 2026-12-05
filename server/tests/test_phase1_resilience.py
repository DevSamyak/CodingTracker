import asyncio
import json
import unittest
from datetime import datetime, timedelta, timezone
from typing import Dict, Optional

import httpx
from fastapi.testclient import TestClient

from app.core.cache import CacheManager
from app.core.errors import CircuitOpenError, NotFoundError, RateLimitError, UpstreamError
from app.core.httpx_client import (
    CircuitBreaker,
    CircuitState,
    HttpxClient,
    ProviderRateLimiter,
    provider_for_url,
)
from app.core.rate_limit import SlidingWindowRateLimiter
from app.db import ContestCacheRepository, Database, bootstrap_schema
from app.providers.base import PlatformProvider
from app.schemas.models import BatchItem, Contest
from app.services.contest_service import ContestService
from app.services.profile_service import ProfileService


class FakeRedisBackend:
    def __init__(self):
        self.store: Dict[str, str] = {}
        self.gets = 0
        self.sets = 0

    async def get(self, key: str) -> Optional[str]:
        self.gets += 1
        return self.store.get(key)

    async def set(self, key: str, value: str, ex_seconds: int) -> None:
        self.sets += 1
        self.store[key] = value

    async def delete(self, key: str) -> None:
        self.store.pop(key, None)

    async def aclose(self) -> None:
        pass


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
    async def test_singleflight_20_concurrent_calls_trigger_one_upstream_fetch(self):
        cache = CacheManager()
        prov = _StubProvider("codeforces", delay=0.02)
        svc = ProfileService({"codeforces": prov}, cache)

        results = await asyncio.gather(*(svc.profile("codeforces", "Tourist") for _ in range(20)))
        self.assertEqual(len(results), 20)
        self.assertEqual(prov.calls, 1)

    async def test_two_tier_l1_and_l2_redis_hydration(self):
        now = [100.0]
        l2 = FakeRedisBackend()
        cache_writer = CacheManager(l2=l2, clock=lambda: now[0], l1_ttl=60.0)
        calls = 0

        async def factory():
            nonlocal calls
            calls += 1
            return {"rating": 2100}

        res1 = await cache_writer.get_swr("profile:cf:tourist", soft_ttl=1800, hard_ttl=86400, factory=factory)
        self.assertEqual(res1.value["rating"], 2100)
        self.assertEqual(calls, 1)
        self.assertEqual(l2.sets, 1)

        # Fresh CacheManager with empty L1 should hit L2 without calling factory
        cache_reader = CacheManager(l2=l2, clock=lambda: now[0], l1_ttl=60.0)
        res2 = await cache_reader.get_swr("profile:cf:tourist", soft_ttl=1800, hard_ttl=86400, factory=factory)
        self.assertEqual(res2.value["rating"], 2100)
        self.assertFalse(res2.stale)
        self.assertEqual(calls, 1)
        self.assertGreaterEqual(l2.gets, 1)

    async def test_swr_serves_stale_immediately_and_refreshes_in_background(self):
        now = [1000.0]
        cache = CacheManager(clock=lambda: now[0])
        version = 0

        async def factory():
            nonlocal version
            version += 1
            await asyncio.sleep(0.01)
            return f"v{version}"

        first = await cache.get_swr("swr:key", soft_ttl=30, hard_ttl=120, factory=factory)
        self.assertEqual(first.value, "v1")
        self.assertFalse(first.stale)

        # Advance past soft_ttl (30s) but within hard_ttl (120s)
        now[0] = 1045.0
        stale = await cache.get_swr("swr:key", soft_ttl=30, hard_ttl=120, factory=factory)
        self.assertEqual(stale.value, "v1")
        self.assertTrue(stale.stale)

        # Let background task finish
        await asyncio.sleep(0.04)
        refreshed = await cache.get_swr("swr:key", soft_ttl=30, hard_ttl=120, factory=factory)
        self.assertEqual(refreshed.value, "v2")
        self.assertFalse(refreshed.stale)
        await cache.aclose()


class CircuitBreakerAndRateLimitTests(unittest.IsolatedAsyncioTestCase):
    async def test_circuit_breaker_transitions_closed_open_half_open_closed(self):
        now = [0.0]
        breaker = CircuitBreaker(failure_threshold=5, open_seconds=600.0, clock=lambda: now[0])

        self.assertEqual(breaker.state("codeforces"), CircuitState.CLOSED)
        for _ in range(4):
            breaker.record_failure("codeforces")
            self.assertEqual(breaker.state("codeforces"), CircuitState.CLOSED)

        # 5th failure opens circuit
        breaker.record_failure("codeforces")
        self.assertEqual(breaker.state("codeforces"), CircuitState.OPEN)
        self.assertFalse(breaker.allow_request("codeforces"))

        # Advance 10 minutes -> HALF_OPEN single probe allowed
        now[0] = 600.0
        self.assertEqual(breaker.state("codeforces"), CircuitState.HALF_OPEN)
        self.assertTrue(breaker.allow_request("codeforces"))
        self.assertFalse(breaker.allow_request("codeforces"))  # single probe only

        # Probe fails -> back to OPEN
        breaker.record_failure("codeforces")
        self.assertEqual(breaker.state("codeforces"), CircuitState.OPEN)

        # Advance another 10m -> probe succeeds -> CLOSED
        now[0] = 1200.0
        self.assertTrue(breaker.allow_request("codeforces"))
        breaker.record_success("codeforces")
        self.assertEqual(breaker.state("codeforces"), CircuitState.CLOSED)

    async def test_httpx_client_trips_on_5xx_429_and_not_404(self):
        now = [0.0]
        sleeps: list[float] = []

        async def fake_sleep(dt: float):
            sleeps.append(dt)
            now[0] += dt

        breaker = CircuitBreaker(failure_threshold=2, open_seconds=600.0, clock=lambda: now[0])
        limiter = ProviderRateLimiter(intervals={"codeforces": 2.0}, clock=lambda: now[0], sleep=fake_sleep)
        client = HttpxClient(circuit_breaker=breaker, rate_limiter=limiter)

        responses = [
            httpx.Response(404, text="not found"),
            httpx.Response(429, text="rate limited"),
            httpx.Response(502, text="bad gateway"),
        ]

        async def fake_request(method, url, **kwargs):
            return responses.pop(0)

        client._client.request = fake_request  # type: ignore[method-assign]

        # 404 does not count toward circuit failures
        with self.assertRaises(Exception):
            await client.get_json("https://codeforces.com/api/user.info")
        self.assertEqual(breaker.state("codeforces"), CircuitState.CLOSED)

        # 429 + 502 = 2 consecutive failures -> OPEN, and rate limiter waited 2s
        with self.assertRaises(Exception):
            await client.get_json("https://codeforces.com/api/user.info")
        with self.assertRaises(Exception):
            await client.get_json("https://codeforces.com/api/user.info")
        self.assertEqual(breaker.state("codeforces"), CircuitState.OPEN)
        self.assertTrue(any(abs(s - 2.0) < 1e-6 for s in sleeps))

        with self.assertRaises(CircuitOpenError):
            await client.get_json("https://codeforces.com/api/user.info")

        await client.aclose()

    def test_provider_url_mapping(self):
        self.assertEqual(provider_for_url("https://codeforces.com/api/contest.list"), "codeforces")
        self.assertEqual(provider_for_url("https://leetcode.com/graphql"), "leetcode")
        self.assertEqual(provider_for_url("https://www.codechef.com/users/x"), "codechef")
        self.assertEqual(provider_for_url("https://kenkoooo.com/atcoder/resources/problems.json"), "atcoder")

    async def test_sliding_window_rate_limiter_memory_fallback(self):
        now = [100.0]
        rl = SlidingWindowRateLimiter(clock=lambda: now[0])
        await rl.enforce("user1", limit=1, window_seconds=300)
        with self.assertRaises(RateLimitError):
            await rl.enforce("user1", limit=1, window_seconds=300)
        now[0] = 401.0
        await rl.enforce("user1", limit=1, window_seconds=300)


class PartialSuccessAndDbFallbackTests(unittest.IsolatedAsyncioTestCase):
    async def test_partial_success_batch_aggregation(self):
        cf = _StubProvider("codeforces")
        cc = _StubProvider("codechef", fail=CircuitOpenError("codechef circuit open"))
        svc = ProfileService({"codeforces": cf, "codechef": cc}, CacheManager())

        resp = await svc.batch_response([
            BatchItem(platform_id="codeforces", handle="tourist"),
            BatchItem(platform_id="codechef", handle="gennady"),
        ])
        self.assertIsNotNone(resp.results[0].profile)
        self.assertIsNone(resp.results[1].profile)
        self.assertIn("circuit open", resp.results[1].error or "")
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

        cache = CacheManager(clock=lambda: now[0].timestamp())
        svc = ContestService(
            {"codeforces": cf, "atcoder": ac},
            cache,
            ttl=900,
            hard_ttl=21600,
            near_soft_ttl=300,
            repo=repo,
            now_fn=lambda: now[0],
        )

        # First fetch succeeds for CF (persisted to DB) and degrades AC
        res1 = await svc.upcoming(["codeforces", "atcoder"])
        self.assertEqual(len(res1.contests), 1)
        self.assertEqual(res1.degraded_providers, ["atcoder"])
        self.assertFalse(res1.stale)

        # Advance 6 minutes (> 5m near-start soft TTL, < 15m normal soft TTL): SWR marks stale
        now[0] = now[0] + timedelta(minutes=6)
        res2 = await svc.upcoming(["codeforces"])
        self.assertTrue(res2.stale)
        await asyncio.sleep(0.02)

        # Clear cache and make CF fail -> should fall back to DB contests_cache!
        cache.clear()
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
