import os
import tempfile
import unittest
from datetime import datetime, timezone
from typing import Any, Dict, List

from fastapi.testclient import TestClient

from langchain_core.runnables import RunnableLambda

from app.config import get_settings
from app.core.cache import CacheManager
from app.core.errors import RateLimitError
from app.core.rate_limit import RedisRateLimiter
from app.db import AIReportRepository, CatalogRepository, Database, bootstrap_schema
from app.providers.base import PlatformProvider
from app.schemas.models import RecommendedProblem, UnifiedProfile
from app.services.analytics_service import AnalyticsService
from app.services.catalog_service import (
    ATCODER_MODELS_URL,
    ATCODER_PROBLEMS_URL,
    CF_PROBLEMSET_URL,
    CatalogService,
)
from app.services.coach_service import CoachService, _LLMCoachDraft, build_coach_llm
from app.services.profile_service import ProfileService
from tests.fakes import FakeHttp


class _CoachStubProfileProvider(PlatformProvider):
    def __init__(self, pid: str, rating: int = 1400):
        super().__init__(None)  # type: ignore[arg-type]
        self.platform_id = pid
        self._rating = rating

    async def profile(self, handle: str) -> UnifiedProfile:
        return UnifiedProfile(
            id=f"{self.platform_id}:{handle}",
            platform_id=self.platform_id,  # type: ignore[arg-type]
            username=handle,
            rating=self._rating,
            max_rating=self._rating + 50,
            problems_solved=120,
            last_updated=datetime.now(timezone.utc),
        )


def _valid_draft(*, include_upsolve: bool = True) -> _LLMCoachDraft:
    return _LLMCoachDraft(
        headline="Clean up greedy timeouts on 2000B",
        rank_cost_analysis="Two TLEs on 2000B and 1 WA on 2000C cost 60 minutes.",
        immediate_upsolve=(
            RecommendedProblem(
                problem_id="2000B",
                name="Greedy Trap",
                url="https://codeforces.com/contest/2000/problem/B",
                reason="Next unsolved problem in contest order.",
            )
            if include_upsolve
            else None
        ),
        seven_day_micro_plan=["Day 1: Upsolve 2000B"],
        recommended_problems=[
            RecommendedProblem(
                problem_id="1901B",
                name="Candidate DP Easy-Mid",
                url="https://codeforces.com/problemset/problem/1901/B",
                reason="Verified DP & greedy drill",
            ),
        ],
    )


def _hallucinated_draft() -> _LLMCoachDraft:
    return _LLMCoachDraft(
        headline="Fix greedy timeouts",
        rank_cost_analysis="Two TLEs on 2000B cost 40 minutes.",
        immediate_upsolve=RecommendedProblem(
            problem_id="FAKE999",
            name="Hallucinated",
            url="https://evil.example.com/hallucinated",
            reason="Bad link",
        ),
        seven_day_micro_plan=["Day 1: Upsolve 2000B"],
        recommended_problems=[
            RecommendedProblem(
                problem_id="FAKE1",
                name="Bogus URL",
                url="https://codeforces.com/problemset/problem/9999/Z",
                reason="Should trigger grounding feedback",
            ),
            RecommendedProblem(
                problem_id="1901B",
                name="Candidate DP Easy-Mid",
                url="https://codeforces.com/problemset/problem/1901/B",
                reason="Verified DP & greedy drill",
            ),
        ],
    )


def _cf_http_double() -> FakeHttp:
    def handler(method: str, url: str, params: Dict[str, Any] | None = None, body: Any = None) -> Any:
        if url == CF_PROBLEMSET_URL:
            return {
                "status": "OK",
                "result": {
                    "problems": [
                        {
                            "contestId": 1900,
                            "index": "A",
                            "name": "Already Solved Problem",
                            "rating": 1450,
                            "tags": ["dp"],
                        },
                        {
                            "contestId": 1901,
                            "index": "B",
                            "name": "Candidate DP Easy-Mid",
                            "rating": 1500,
                            "tags": ["dp", "greedy"],
                        },
                        {
                            "contestId": 1902,
                            "index": "C",
                            "name": "Candidate Graph Ladder",
                            "rating": 1550,
                            "tags": ["graphs", "dp"],
                        },
                        {
                            "contestId": 1903,
                            "index": "D",
                            "name": "Candidate Binary Search",
                            "rating": 1600,
                            "tags": ["binary search"],
                        },
                        {
                            "contestId": 1999,
                            "index": "F",
                            "name": "Way Too Hard",
                            "rating": 2600,
                            "tags": ["dp"],
                        },
                    ]
                },
            }
        if url == ATCODER_PROBLEMS_URL:
            return [{"id": "abc300_c", "contest_id": "abc300", "title": "Cross"}]
        if url == ATCODER_MODELS_URL:
            return {"abc300_c": {"difficulty": 650}}
        if "contest.standings" in url:
            return {
                "status": "OK",
                "result": {
                    "contest": {"id": 2000, "name": "Codeforces Round #2000", "startTimeSeconds": 1_000_000},
                    "problems": [
                        {"contestId": 2000, "index": "A", "name": "Warmup", "rating": 900, "tags": ["math"]},
                        {"contestId": 2000, "index": "B", "name": "Greedy Trap", "rating": 1200, "tags": ["greedy"]},
                        {"contestId": 2000, "index": "C", "name": "DP Wall", "rating": 1500, "tags": ["dp"]},
                        {"contestId": 2000, "index": "D", "name": "Trees", "rating": 1800, "tags": ["trees"]},
                    ],
                },
            }
        if "user.status" in url:
            return {
                "status": "OK",
                "result": [
                    # Solved catalog problem 1900A previously -> must be excluded from recommendations
                    {
                        "contestId": 1900,
                        "creationTimeSeconds": 900_000,
                        "verdict": "OK",
                        "problem": {"contestId": 1900, "index": "A", "name": "Already Solved Problem", "rating": 1450, "tags": ["dp"]},
                    },
                    # Contest 2000 Problem A: 1 WA + OK at +15m -> 20m penalty lost
                    {
                        "contestId": 2000,
                        "creationTimeSeconds": 1_000_600,
                        "verdict": "WRONG_ANSWER",
                        "problem": {"contestId": 2000, "index": "A", "name": "Warmup", "rating": 900, "tags": ["math"]},
                    },
                    {
                        "contestId": 2000,
                        "creationTimeSeconds": 1_000_900,
                        "verdict": "OK",
                        "problem": {"contestId": 2000, "index": "A", "name": "Warmup", "rating": 900, "tags": ["math"]},
                    },
                    # Contest 2000 Problem B: 2 TLEs + never solved -> 40m penalty lost, first unsolved target!
                    {
                        "contestId": 2000,
                        "creationTimeSeconds": 1_001_500,
                        "verdict": "TIME_LIMIT_EXCEEDED",
                        "problem": {"contestId": 2000, "index": "B", "name": "Greedy Trap", "rating": 1200, "tags": ["greedy"]},
                    },
                    {
                        "contestId": 2000,
                        "creationTimeSeconds": 1_002_100,
                        "verdict": "TIME_LIMIT_EXCEEDED",
                        "problem": {"contestId": 2000, "index": "B", "name": "Greedy Trap", "rating": 1200, "tags": ["greedy"]},
                    },
                    # Contest 2000 Problem C: 1 WA + never solved -> 20m penalty lost
                    {
                        "contestId": 2000,
                        "creationTimeSeconds": 1_003_000,
                        "verdict": "WRONG_ANSWER",
                        "problem": {"contestId": 2000, "index": "C", "name": "DP Wall", "rating": 1500, "tags": ["dp"]},
                    },
                ],
            }
        raise AssertionError(f"Unexpected URL: {url}")

    return FakeHttp(handler)


class Phase3CoachTests(unittest.IsolatedAsyncioTestCase):
    async def test_catalog_sync_and_deterministic_autopsy_math(self) -> None:
        http = _cf_http_double()
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            catalog_repo = CatalogRepository(db)
            catalog_svc = CatalogService(http=http, repo=catalog_repo)
            sync1 = await catalog_svc.sync_catalog()
            self.assertEqual(sync1.codeforces_count, 5)
            self.assertEqual(sync1.atcoder_count, 1)
            self.assertEqual(sync1.total_upserted, 6)
            # Idempotent re-sync
            sync2 = await catalog_svc.sync_catalog()
            self.assertEqual(sync2.total_upserted, 6)

            profiles = ProfileService(
                {"codeforces": _CoachStubProfileProvider("codeforces", rating=1400)},
                CacheManager(),
            )
            analytics = AnalyticsService(http=http, profiles=profiles, catalog_repo=catalog_repo)
            res = await analytics.build_autopsy("codeforces", "alice", "2000")
            m = res.metrics

            self.assertEqual(m.solved_count, 1)
            self.assertEqual(m.total_problems, 4)
            # First AC at 1_000_900 - 1_000_000 = 900s = 15.0m
            self.assertEqual(m.time_to_first_ac_minutes, 15.0)
            # 1 WA on A (20m) + 2 TLE on B (40m) + 1 WA on C (20m) = 80m lost
            self.assertEqual(m.total_penalty_minutes_lost, 80)
            self.assertIsNotNone(m.next_unsolved_upsolve_target)
            self.assertEqual(m.next_unsolved_upsolve_target.problem_id, "2000B")  # type: ignore[union-attr]
            self.assertTrue(any(row.tag == "dp" for row in m.topic_accuracy_matrix))

            # Catalog filtering excludes already solved 1900A and out-of-band 1999F
            cand_ids = {c.problem_id for c in res.candidates}
            self.assertNotIn("1900A", cand_ids)
            self.assertNotIn("1999F", cand_ids)
            self.assertIn("1901B", cand_ids)
        finally:
            await db.dispose()

    async def test_lcel_self_correction_and_cache_short_circuit(self) -> None:
        http = _cf_http_double()
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            catalog_repo = CatalogRepository(db)
            await CatalogService(http=http, repo=catalog_repo).sync_catalog()
            profiles = ProfileService(
                {"codeforces": _CoachStubProfileProvider("codeforces", rating=1400)},
                CacheManager(),
            )
            analytics = AnalyticsService(http=http, profiles=profiles, catalog_repo=catalog_repo)
            report_repo = AIReportRepository(db)

            prompts_seen: List[str] = []

            async def flaky_then_valid(prompt: str) -> _LLMCoachDraft:
                prompts_seen.append(prompt)
                if len(prompts_seen) == 1:
                    return _hallucinated_draft()
                return _valid_draft()

            fake_llm = RunnableLambda(flaky_then_valid).with_config(tags=["gemini"])
            from unittest.mock import AsyncMock
            redis = AsyncMock()
            redis.pipeline.side_effect = [[1, 1], [2, 0], [3, 0]]
            limiter = RedisRateLimiter(redis)
            coach = CoachService(analytics=analytics, report_repo=report_repo, llm=fake_llm, rate_limiter=limiter)

            report = await coach.contest_review(
                platform_id="codeforces",
                handle="alice",
                contest_id="2000",
                rate_limit_key="user-1",
            )
            # Attempt 1 hallucinated -> feedback attached -> attempt 2 corrected cleanly
            self.assertEqual(len(prompts_seen), 2)
            self.assertNotIn("alice", prompts_seen[0])
            self.assertIn("CORRECTION REQUIRED", prompts_seen[1])
            self.assertIn("https://evil.example.com/hallucinated", prompts_seen[1])
            self.assertEqual(report.provider, "gemini")
            self.assertFalse(report.cached)
            rec_urls = [r.url for r in report.recommended_problems]
            self.assertNotIn("https://evil.example.com/hallucinated", rec_urls)
            self.assertIn("https://codeforces.com/problemset/problem/1901/B", rec_urls)
            self.assertIsNotNone(report.immediate_upsolve)
            self.assertEqual(report.immediate_upsolve.problem_id, "2000B")  # type: ignore[union-attr]

            # (a) Cache hit short-circuits before generate_report (0 additional LLM calls) & bypasses rate limit
            cached = await coach.contest_review(
                platform_id="codeforces",
                handle="alice",
                contest_id="2000",
                rate_limit_key="user-1",
            )
            self.assertTrue(cached.cached)
            self.assertEqual(len(prompts_seen), 2)

            # Daily cap of 2 new uncached reviews enforces 429 on 3rd contest
            await coach.contest_review(
                platform_id="codeforces",
                handle="alice",
                contest_id="2001",
                rate_limit_key="user-1",
            )
            with self.assertRaises(RateLimitError):
                await coach.contest_review(
                    platform_id="codeforces",
                    handle="alice",
                    contest_id="2002",
                    rate_limit_key="user-1",
                )
        finally:
            await db.dispose()

    async def test_lcel_max_retry_cap_and_gemini_429_groq_failover(self) -> None:
        http = _cf_http_double()
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            catalog_repo = CatalogRepository(db)
            await CatalogService(http=http, repo=catalog_repo).sync_catalog()
            profiles = ProfileService(
                {"codeforces": _CoachStubProfileProvider("codeforces", rating=1400)},
                CacheManager(),
            )
            analytics = AnalyticsService(http=http, profiles=profiles, catalog_repo=catalog_repo)
            report_repo = AIReportRepository(db)

            # (c) Max retry cap: Gemini returns hallucinated draft twice -> stops at 2 attempts & sanitizer fixes before DB save
            gemini_calls = 0

            async def always_hallucinate(_: str) -> _LLMCoachDraft:
                nonlocal gemini_calls
                gemini_calls += 1
                return _hallucinated_draft()

            capped_coach = CoachService(
                analytics=analytics,
                report_repo=report_repo,
                llm=RunnableLambda(always_hallucinate).with_config(tags=["gemini"]),
            )
            capped_report = await capped_coach.contest_review(
                platform_id="codeforces",
                handle="alice",
                contest_id="2000",
            )
            self.assertEqual(gemini_calls, 2)
            rec_urls = [r.url for r in capped_report.recommended_problems]
            self.assertNotIn("https://evil.example.com/hallucinated", rec_urls)
            self.assertNotIn("https://codeforces.com/problemset/problem/9999/Z", rec_urls)
            self.assertIn("https://codeforces.com/problemset/problem/1901/B", rec_urls)
            self.assertIsNotNone(capped_report.immediate_upsolve)
            self.assertEqual(capped_report.immediate_upsolve.problem_id, "2000B")  # type: ignore[union-attr]
            persisted = await report_repo.get("codeforces", "alice", "2000")
            self.assertIsNotNone(persisted)
            assert persisted is not None
            self.assertNotIn(
                "https://codeforces.com/problemset/problem/9999/Z",
                [r.url for r in persisted.recommended_problems],
            )

            # (d) Gemini 429 automatically fails over to Groq via LCEL .with_fallbacks()
            self.assertIsNone(build_coach_llm(gemini_api_key="", groq_api_key=""))
            self.assertIsNotNone(build_coach_llm(gemini_api_key="k1", groq_api_key="k2"))

            primary_calls = 0
            groq_calls = 0

            async def gemini_429(_: str) -> _LLMCoachDraft:
                nonlocal primary_calls
                primary_calls += 1
                raise RuntimeError("HTTP 429 Too Many Requests")

            async def groq_ok(_: str) -> _LLMCoachDraft:
                nonlocal groq_calls
                groq_calls += 1
                return _valid_draft(include_upsolve=False)

            failover_llm = RunnableLambda(gemini_429).with_config(tags=["gemini"]).with_fallbacks(
                [RunnableLambda(groq_ok).with_config(tags=["groq"])]
            )
            failover_coach = CoachService(
                analytics=analytics,
                report_repo=report_repo,
                llm=failover_llm,
            )
            failover_report = await failover_coach.contest_review(
                platform_id="codeforces",
                handle="alice",
                contest_id="2000",
                force_regenerate=True,
            )
            self.assertEqual(primary_calls, 1)
            self.assertEqual(groq_calls, 1)
            self.assertEqual(failover_report.provider, "groq")
            self.assertEqual(failover_report.headline, "Clean up greedy timeouts on 2000B")
        finally:
            await db.dispose()

    def test_deterministic_fallback_and_internal_catalog_route(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            db_path = os.path.join(tmpdir, "test_coach.db")
            old_env = {
                k: os.environ.get(k)
                for k in ("INTERNAL_CRON_SECRET", "CPT_LOCAL_SQLITE_URL", "GEMINI_API_KEY", "GROQ_API_KEY")
            }
            os.environ["INTERNAL_CRON_SECRET"] = "cron-secret-3"
            os.environ["CPT_LOCAL_SQLITE_URL"] = f"sqlite+aiosqlite:///{db_path}"
            os.environ["GEMINI_API_KEY"] = ""
            os.environ["GROQ_API_KEY"] = ""
            get_settings.cache_clear()
            try:
                from app.main import app

                with TestClient(app) as client:
                    # Unauthorized sync-catalog rejected
                    unauth = client.post("/internal/jobs/sync-catalog")
                    self.assertEqual(unauth.status_code, 401)

                    # Wire fake http into catalog & analytics cleanly
                    fake_http = _cf_http_double()
                    svc = app.state.services
                    svc.catalog._http = fake_http
                    svc.coach._analytics._http = fake_http
                    svc.coach._analytics._profiles._providers["codeforces"] = _CoachStubProfileProvider(
                        "codeforces", rating=1400
                    )

                    sync_res = client.post(
                        "/internal/jobs/sync-catalog",
                        headers={"X-Cron-Secret": "cron-secret-3"},
                    )
                    self.assertEqual(sync_res.status_code, 200)
                    self.assertEqual(sync_res.json()["totalUpserted"], 6)

                    review_res = client.post(
                        "/api/v1/coach/contest-review",
                        json={"platformId": "codeforces", "handle": "alice", "contestId": "2000"},
                    )
                    self.assertEqual(review_res.status_code, 200)
                    body = review_res.json()
                    self.assertEqual(body["provider"], "deterministic")
                    self.assertEqual(body["analysisVersion"], 2)
                    self.assertTrue(body["metrics"]["signals"]["lowDataMode"])
                    self.assertIn("10 submissions", body["rankCostAnalysis"])
                    self.assertEqual(body["metrics"]["totalPenaltyMinutesLost"], 80)
                    self.assertEqual(body["metrics"]["attemptedCount"], 3)
                    self.assertAlmostEqual(body["metrics"]["solveAccuracyPct"], 33.3, places=1)
                    self.assertEqual(body["metrics"]["wrongSubmissions"], 4)
                    self.assertEqual(body["metrics"]["lastAcMinutes"], 15.0)
                    self.assertEqual(body["immediateUpsolve"]["problemId"], "2000B")
                    plan_text = "\n".join(body["sevenDayMicroPlan"]).lower()
                    self.assertIn("virtual contest", plan_text)
                    self.assertIn("sprint", plan_text)
                    for slop in ("great effort", "consistency is key", "unlock your potential", "keep practicing", "delve into"):
                        self.assertNotIn(slop, plan_text)
            finally:
                for k, v in old_env.items():
                    if v is None:
                        os.environ.pop(k, None)
                    else:
                        os.environ[k] = v
                get_settings.cache_clear()

    async def test_performance_trend_tiers_first_round_and_v2_cache_busting(self) -> None:
        from app.schemas.models import ContestResult
        from app.services.analytics_service import (
            _SubmissionItem,
            _build_performance_trend,
            compute_autopsy_metrics,
        )

        # Previous contest history (newest first): 2000 -> 1999 -> 1998
        history = [
            ContestResult(event="CF Round 2000", contest_id="2000", place=300, rating_change=62, new_rating=1462),
            ContestResult(event="CF Round 1999", contest_id="1999", place=900, rating_change=-10, new_rating=1400),
            ContestResult(event="CF Round 1998", contest_id="1998", place=1200, rating_change=None, new_rating=1410),
        ]
        all_subs = [
            _SubmissionItem("1999A", "A", "P1", 900, ["math"], "https://example.com/1", "OK", True, 100, "1999"),
            _SubmissionItem("1999B", "B", "P2", 1200, ["greedy"], "https://example.com/2", "WRONG_ANSWER", False, 200, "1999"),
            _SubmissionItem("1999B", "B", "P2", 1200, ["greedy"], "https://example.com/2", "WRONG_ANSWER", False, 250, "1999"),
        ]

        # Exceptional (+2 solved & +62 rating vs 1999)
        exc_trend = _build_performance_trend(
            contest_id="2000",
            contest_name="CF Round 2000",
            solved_count=3,
            wrong_submissions=0,
            history=history,
            all_submissions=all_subs,
        )
        self.assertIsNotNone(exc_trend)
        assert exc_trend is not None
        self.assertEqual(exc_trend.tier, "Exceptional")
        self.assertEqual(exc_trend.delta_solved, 2)
        self.assertEqual(exc_trend.delta_rating, 62)
        self.assertEqual(exc_trend.delta_wrong_submissions, -2)

        # Better than last round (+1 solved vs 1999, moderate rating)
        better_trend = _build_performance_trend(
            contest_id="2000",
            contest_name="CF Round 2000",
            solved_count=2,
            wrong_submissions=1,
            history=[
                ContestResult(event="CF Round 2000", contest_id="2000", place=500, rating_change=20, new_rating=1420),
                history[1],
            ],
            all_submissions=all_subs,
        )
        assert better_trend is not None
        self.assertEqual(better_trend.tier, "Better than last round")

        # On par (same solved, same wrongs, tiny delta)
        on_par_trend = _build_performance_trend(
            contest_id="2000",
            contest_name="CF Round 2000",
            solved_count=1,
            wrong_submissions=2,
            history=[
                ContestResult(event="CF Round 2000", contest_id="2000", place=800, rating_change=4, new_rating=1404),
                history[1],
            ],
            all_submissions=all_subs,
        )
        assert on_par_trend is not None
        self.assertEqual(on_par_trend.tier, "On par")

        # Slightly lagged (0 vs 1 solved & negative rating)
        lag_trend = _build_performance_trend(
            contest_id="2000",
            contest_name="CF Round 2000",
            solved_count=0,
            wrong_submissions=3,
            history=[
                ContestResult(event="CF Round 2000", contest_id="2000", place=1500, rating_change=-30, new_rating=1370),
                history[1],
            ],
            all_submissions=all_subs,
        )
        assert lag_trend is not None
        self.assertEqual(lag_trend.tier, "Slightly lagged")

        # First-ever rated contest (1998) handles gracefully with zero fabricated delta
        first_trend = _build_performance_trend(
            contest_id="1998",
            contest_name="CF Round 1998",
            solved_count=1,
            wrong_submissions=1,
            history=history,
            all_submissions=all_subs,
        )
        assert first_trend is not None
        self.assertEqual(first_trend.tier, "First round")
        self.assertTrue(first_trend.is_first_contest)
        self.assertIsNone(first_trend.delta_solved)
        self.assertIsNone(first_trend.delta_rating)

        # Deterministic duration + clock check
        m = compute_autopsy_metrics(
            platform_id="codeforces",
            handle="alice",
            contest_id="2000",
            contest_name="CF Round 2000",
            user_rating=1400,
            contest_start_sec=1000,
            contest_duration_minutes=120,
            contest_problems=[],
            contest_submissions=[
                _SubmissionItem("2000A", "A", "A", 900, ["math"], "https://example.com/a", "OK", True, 1600),
                _SubmissionItem("2000B", "B", "B", 1300, ["dp"], "https://example.com/b", "WRONG_ANSWER", False, 2200),
                _SubmissionItem("2000B", "B", "B", 1300, ["dp"], "https://example.com/b", "OK", True, 3400),
            ],
        )
        self.assertEqual(m.solved_count, 2)
        self.assertEqual(m.attempted_count, 2)
        self.assertEqual(m.solve_accuracy_pct, 100.0)
        self.assertEqual(m.wrong_submissions, 1)
        self.assertEqual(m.time_to_first_ac_minutes, 10.0)
        self.assertEqual(m.last_ac_minutes, 40.0)
        self.assertEqual(m.contest_duration_minutes, 120)

        # v2 cache busting: stale v1 cached report regenerates cleanly to v2
        http = _cf_http_double()
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            catalog_repo = CatalogRepository(db)
            await CatalogService(http=http, repo=catalog_repo).sync_catalog()
            profiles = ProfileService(
                {"codeforces": _CoachStubProfileProvider("codeforces", rating=1400)},
                CacheManager(),
            )
            analytics = AnalyticsService(http=http, profiles=profiles, catalog_repo=catalog_repo)
            report_repo = AIReportRepository(db)
            coach = CoachService(analytics=analytics, report_repo=report_repo)

            first = await coach.contest_review(platform_id="codeforces", handle="alice", contest_id="2000")
            self.assertEqual(first.analysis_version, 2)
            # Overwrite DB with legacy v1 report
            v1_stale = first.model_copy(update={"analysis_version": 1, "headline": "OLD STALE V1"})
            await report_repo.save(v1_stale)

            regenerated = await coach.contest_review(platform_id="codeforces", handle="alice", contest_id="2000")
            self.assertFalse(regenerated.cached)
            self.assertEqual(regenerated.analysis_version, 2)
            self.assertNotEqual(regenerated.headline, "OLD STALE V1")
        finally:
            await db.dispose()


def test_recent_diagnostics_and_upsolve_window():
    from app.services.analytics_service import DAY, _SubmissionItem, compute_signals
    now = 100 * DAY
    rows = [
        _SubmissionItem(str(i), "A", "A", 1350 if i < 8 else 1650, ["dp"], "",
                        "WRONG_ANSWER" if i < 5 else "OK", i >= 5, now - 10 * DAY,
                        str(i % 2), "live" if i < 8 else "practice")
        for i in range(12)
    ]
    rounds = {"0": (now - 9 * DAY, ["6", "B"]), "1": (now - 9 * DAY, ["5", "C"])}
    signals = compute_signals(rows, 1450, now, rounds)
    assert {"contest_execution_gap", "high_wa_rate", "low_upsolving"} <= set(signals.flags)
    assert signals.eligible_contests == 2
    assert compute_signals(rows[:2], 1450, now, rounds).low_data_mode
    rows[-1].problem_id = "B"
    rows[-1].timestamp_sec = now - 5 * DAY
    assert compute_signals(rows, 1450, now, rounds).upsolved == 1


def test_strict_pool_excludes_solved_out_of_band_and_unverified():
    import asyncio
    from unittest.mock import AsyncMock
    from app.services.catalog_service import parse_codeforces_catalog, practice_pool
    rows = parse_codeforces_catalog({"status": "OK", "result": {"problems": [
        {"contestId": i, "index": "A", "name": "Task", "rating": rating}
        for i, rating in enumerate([1099, 1100, 1150, 1200, 1250, 1251])
    ]}})
    rows[3].url = "https://evil.example.com/3/A"
    store = AsyncMock()
    store.find_candidates.return_value = rows
    pool = asyncio.run(practice_pool(store, "codeforces", 1000, ["math"], {"2A"}))
    assert [p.problem_id for p in pool] == ["1A", "4A"]


def _persona(rating, tags, count=12):
    from app.services.analytics_service import DAY, _SubmissionItem, compute_signals
    now = 100 * DAY
    rows = [
        _SubmissionItem(str(i), "A", "Task", 1350 if i < 8 else 1650, tags, "",
                        "WRONG_ANSWER" if i < 5 else "OK", i >= 5, now - DAY,
                        str(i % 2), "live" if count >= 10 and i < 8 else "practice")
        for i in range(count)
    ]
    return compute_signals(rows, rating, now, {})


def _practice_ratings(rating):
    import asyncio
    from unittest.mock import AsyncMock
    from app.services.catalog_service import parse_codeforces_catalog, practice_pool
    store = AsyncMock()
    store.find_candidates.return_value = parse_codeforces_catalog({"status": "OK", "result": {"problems": [
        {"contestId": i, "index": "A", "name": "Task", "rating": rating + i}
        for i in range(50, 301, 10)
    ]}})
    pool = asyncio.run(practice_pool(store, "codeforces", rating, [], set()))
    assert len(pool) == 10
    return [p.rating for p in pool]


def test_beginner_persona():
    signals = _persona(1000, ["math", "advanced dp", "segment trees"])
    assert signals.tier == "beginner" and set(signals.topic_scores) == {"math"}
    assert all(1100 <= r <= 1250 for r in _practice_ratings(1000))


def test_intermediate_persona():
    signals = _persona(1450, ["binary search", "math"])
    assert signals.tier == "intermediate"
    assert (signals.practice_median, signals.contest_median) == (1650, 1350)
    assert {"high_wa_rate", "contest_execution_gap"} <= set(signals.flags)


def test_advanced_persona():
    signals = _persona(1900, ["trees", "advanced dp", "math"])
    assert signals.tier == "advanced" and set(signals.topic_scores) == {"trees", "advanced dp"}
    assert all(2000 <= r <= 2150 for r in _practice_ratings(1900))


def test_inactive_persona_and_prompt():
    from app.schemas.models import ContestAutopsyMetrics
    from app.services.analytics_service import AutopsyResult
    from app.services.coach_service import build_anonymized_prompt, sanitize_llm_draft
    signals = _persona(0, ["dp"], count=2)
    assert signals.low_data_mode and not signals.flags and not signals.topic_scores
    metrics = ContestAutopsyMetrics(platform_id="codeforces", handle="alice", contest_id="42",
                                    contest_name="Round", signals=signals)
    result = AutopsyResult(metrics)
    prompt = build_anonymized_prompt(result)
    assert "Evidence first" in prompt and "Keep practicing" in prompt and "alice" not in prompt
    safe = sanitize_llm_draft(_hallucinated_draft(), result)
    assert "2 submissions and 0 verified live contests" in safe.rank_cost_analysis
    assert "10–15" in safe.seven_day_micro_plan[1]
    assert not safe.recommended_problems and "evil.example" not in safe.model_dump_json()


def test_recent_timeouts_and_weighted_topics():
    from app.services.analytics_service import DAY, _SubmissionItem, compute_signals
    now = 100 * DAY
    rows = [
        _SubmissionItem(str(i), "A", "Task", 1150, ["math"], "",
                        "TLE" if i < 3 else "OK", i >= 3, now - DAY,
                        str(i % 2), "live")
        for i in range(10)
    ]
    rows.append(_SubmissionItem("old", "A", "Task", 1150, ["math"], "", "WA", False, DAY))
    signals = compute_signals(rows, 1050, now, {})
    assert signals.topic_scores == {"math": .475}
    assert signals.timeouts == 3 and "complexity_estimation_issues" in signals.flags
    assert "high_wa_rate" not in signals.flags
    assert signals.upsolving_ratio is None


def test_topic_summary_combines_bands_and_deduplicates_resubmissions():
    from app.services.analytics_service import _SubmissionItem, compute_autopsy_metrics
    rows = [
        _SubmissionItem(pid, pid, pid, rating, ["math"], "", verdict, verdict == "OK", i + 1)
        for i, (pid, rating, verdict) in enumerate([("A", 800, "WA"), ("A", 800, "OK"), ("B", 1800, "WA")])
    ]
    metrics = compute_autopsy_metrics(platform_id="codeforces", handle="alice", contest_id="1",
                                      contest_name="Round", user_rating=1050, contest_start_sec=1,
                                      contest_problems=[], contest_submissions=rows)
    summary, = metrics.topic_summary
    assert (summary.solved, summary.attempted, summary.accuracy_pct, summary.mastery) == (1, 2, 50, "medium")


class RoundSelectionTests(unittest.IsolatedAsyncioTestCase):
    async def test_legacy_history_and_round_numbers_use_provider_id(self):
        from unittest.mock import AsyncMock
        from app.schemas.models import ContestResult
        profiles = AsyncMock()
        analytics = AnalyticsService(http=AsyncMock(), profiles=profiles, catalog_repo=AsyncMock())
        profiles.contest_history.return_value = [
            ContestResult(event="Codeforces Round #965 (Div. 2)", contest_id="1998",
                          date=datetime.fromtimestamp(1700000000, timezone.utc)),
            ContestResult(event="Codeforces Round #966 (Div. 2)", contest_id="2000"),
        ]
        for key in ["#965", "history:1700000000", "event:Codeforces Round #965 (Div. 2)", "1998"]:
            self.assertEqual(await analytics.resolve_contest("codeforces", "alice", key), "1998")
        self.assertEqual(await analytics.resolve_contest("codeforces", "alice", "#966"), "2000")
        profiles.contest_history.return_value = [ContestResult(event="Special round", contest_id="abc333")]
        self.assertEqual(await analytics.resolve_contest("atcoder", "alice", "event:Special round"), "abc333")

    async def test_leetcode_uses_only_selected_attended_round(self):
        from unittest.mock import AsyncMock
        from app.providers.leetcode import parse_contest_results
        from app.core.errors import BadRequestError
        profiles = AsyncMock()
        profiles.contest_history.return_value = parse_contest_results([
            {"attended": True, "rating": 1500, "ranking": 440, "problemsSolved": 1, "totalProblems": 4,
             "contest": {"title": "Weekly Contest 77", "startTime": 1700000000}},
            {"attended": True, "rating": 1550, "ranking": 80, "problemsSolved": 3, "totalProblems": 4,
             "contest": {"title": "Biweekly Contest 77", "startTime": 1700200000}},
        ])
        http = AsyncMock()
        analytics = AnalyticsService(http=http, profiles=profiles, catalog_repo=AsyncMock())
        repo = AsyncMock()
        repo.get.return_value = None
        coach = CoachService(analytics=analytics, report_repo=repo)
        report = await coach.contest_review(platform_id="leetcode", handle="alice", contest_id="biweekly-contest-77")
        result = report.model_dump(by_alias=True)["metrics"]["contestResult"]
        self.assertEqual((result["place"], result["ratingChange"], result["solvedCount"]), (80, 50, 3))
        self.assertEqual(report.metrics.contest_name, "Biweekly Contest 77")
        http.post_json.assert_not_awaited()
        with self.assertRaises(BadRequestError):
            await coach.contest_review(platform_id="leetcode", handle="alice", contest_id="weekly-contest-88")
