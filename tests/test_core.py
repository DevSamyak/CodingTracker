import asyncio
import unittest
from datetime import datetime, timedelta, timezone


from app.core.errors import BadRequestError
from app.providers.base import day_key, phase_for, validate_handle, with_deltas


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
