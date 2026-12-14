import asyncio
import unittest
from datetime import datetime, timedelta, timezone

from app.core.cache import CacheStore
from app.core.errors import BadRequestError
from app.db import Database, bootstrap_schema
from app.providers.base import day_key, phase_for, validate_handle, with_deltas


class CacheTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.db = Database("sqlite+aiosqlite:///:memory:")
        await bootstrap_schema(self.db.engine)

    async def asyncTearDown(self):
        await self.db.dispose()

    async def test_caches_until_ttl(self):
        now = [datetime(2026, 1, 1, tzinfo=timezone.utc)]
        cache = CacheStore(self.db, now_fn=lambda: now[0])
        calls = 0

        async def factory():
            nonlocal calls
            calls += 1
            return calls

        self.assertEqual((await cache.get_or_fetch("k", 10, factory)).value, 1)
        self.assertEqual((await cache.get_or_fetch("k", 10, factory)).value, 1)
        now[0] = now[0] + timedelta(seconds=11)
        self.assertEqual((await cache.get_or_fetch("k", 10, factory)).value, 2)

    async def test_serves_stale_on_error_and_never_caches_failures(self):
        now = [datetime(2026, 1, 1, tzinfo=timezone.utc)]
        cache = CacheStore(self.db, now_fn=lambda: now[0])

        async def boom():
            raise ValueError("nope")

        with self.assertRaises(ValueError):
            await cache.get_or_fetch("k", 10, boom)

        async def ok():
            return 7

        first = await cache.get_or_fetch("k", 10, ok)
        self.assertEqual(first.value, 7)
        self.assertFalse(first.stale)

        # Expire TTL and fail upstream -> old value returned marked stale
        now[0] = now[0] + timedelta(seconds=20)
        fallback = await cache.get_or_fetch("k", 10, boom)
        self.assertEqual(fallback.value, 7)
        self.assertTrue(fallback.stale)


class HelperTests(unittest.TestCase):
    def test_validate_handle(self):
        self.assertEqual(validate_handle("  tourist "), "tourist")
        self.assertEqual(validate_handle("a.b-c_d9"), "a.b-c_d9")
        for bad in ("", "a/b", "a b", "../x", "x" * 65, "a?b=1", "a#b"):
            with self.assertRaises(BadRequestError):
                validate_handle(bad)

    def test_day_key_respects_offset(self):
        ts = datetime(2026, 10, 7, 20, 0, tzinfo=timezone.utc).timestamp()
        self.assertEqual(day_key(ts, 0), "2026-10-07")
        self.assertEqual(day_key(ts, 330), "2026-10-08")  # IST has already rolled over
        self.assertEqual(day_key(ts, -300), "2026-10-07")

    def test_phase_for(self):
        now = datetime(2026, 1, 1, tzinfo=timezone.utc)
        h = timedelta(hours=1)
        self.assertEqual(phase_for(now + h, now + 2 * h, now), "upcoming")
        self.assertEqual(phase_for(now - h, now + h, now), "running")
        self.assertEqual(phase_for(now - 2 * h, now - h, now), "finished")

    def test_with_deltas(self):
        out = with_deltas([{"event": "A", "new_rating": 1000}, {"event": "B", "new_rating": 1100},
                           {"event": "C", "new_rating": 1050}])
        self.assertEqual([r.rating_change for r in out], [None, 100, -50])


if __name__ == "__main__":
    unittest.main()
