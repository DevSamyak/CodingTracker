import os
import tempfile
import unittest
from datetime import datetime, timezone
from typing import Any, Dict, List

from fastapi.testclient import TestClient

from langchain_core.runnables import RunnableLambda

from sqlalchemy import select

from app.config import get_settings
from app.core.cache import CacheStore
from app.core.errors import RateLimitError
from app.db import AIReport, Database, bootstrap_schema
from app.providers.base import PlatformProvider
from app.schemas.models import ContestCoachReport, ContestResult, ProblemCandidate, RecommendedProblem, UnifiedProfile
from app.services.analytics_service import AnalyticsService, select_practice, compute_autopsy_metrics, _SubmissionItem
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
    async def test_leetcode_history_only_without_coaching_quota(self):
        from unittest.mock import AsyncMock
        profiles = AsyncMock()
        profiles.contest_history.return_value = [ContestResult(event="Weekly Contest 405", place=42)]
        analytics = AnalyticsService(http=_cf_http_double(), profiles=profiles, db=None)
        report = await CoachService(analytics=analytics, db=None).contest_review(
            platform_id="leetcode", handle="alice", contest_id="weekly-contest-405"
        )
        self.assertEqual(report.contest_result.place, 42)
        self.assertIsNone(report.metrics.solve_accuracy_pct)
        self.assertFalse(report.seven_day_micro_plan)
        self.assertFalse(report.recommended_problems)

    def test_accuracy_counts_only_judged_attempts_through_first_acceptance(self):
        def metrics(verdicts):
            submissions = [_SubmissionItem("1A", "A", "One", 900, ["dp"], "https://example.org/a",
                                          verdict, verdict == "OK", i) for i, verdict in enumerate(verdicts)]
            return compute_autopsy_metrics(platform_id="codeforces", handle="alice", contest_id="1",
                contest_name="Round", user_rating=1350, contest_start_sec=0,
                contest_problems=[], contest_submissions=submissions)

        self.assertIsNone(metrics(["CE", "TESTING"]).solve_accuracy_pct)
        self.assertEqual(metrics(["WA"]).solve_accuracy_pct, 0)
        from app.services.analytics_service import AutopsyResult
        from app.services.coach_service import build_deterministic_draft
        perfect = metrics(["OK"])
        self.assertEqual(perfect.solve_accuracy_pct, 100)
        draft = build_deterministic_draft(AutopsyResult(metrics=perfect))
        self.assertIsNone(draft.immediate_upsolve)
        self.assertEqual(len(draft.seven_day_micro_plan), 7)
        self.assertNotIn("missed", draft.seven_day_micro_plan[0])
        self.assertFalse(draft.recommended_problems)
        result = metrics(["CE", "WA", "TLE", "OK", "WA", "OK"])
        self.assertEqual(result.solve_accuracy_pct, 33.3)
        self.assertEqual(result.topic_accuracy_matrix[0].accuracy_pct, 33.3)
        self.assertEqual(result.problem_breakdown[0].attempts, 3)

        def problem(pid, rating, topic):
            return ProblemCandidate(platform_id="codeforces", problem_id=pid, name=pid,
                rating=rating, tags=[topic], url=f"https://codeforces.com/problemset/problem/{pid}/A")
        pool = [problem("1", 1450, "dp"), problem("2", 1550, "dp"), problem("3", 1551, "dp"),
                problem("4", 1500, "math"), problem("5", 1450, "dp"), problem("6", None, "dp")]
        self.assertEqual([p.problem_id for p in select_practice(pool, result, ["dp"], {"5"})], ["1", "2"])
        result.user_rating = 0
        self.assertFalse(select_practice(pool, result, ["dp"], set()))

    async def test_later_practice_ac_and_empty_catalog(self):
        http = _cf_http_double()
        original = http.handler

        def handler(method, url, params, body):
            data = original(method, url, params, body)
            if "user.status" in url:
                for sub in data["result"]:
                    sub["author"] = {"participantType": "CONTESTANT"}
                data["result"].append(dict(data["result"][3], verdict="OK", creationTimeSeconds=1100000,
                                           author={"participantType": "PRACTICE"}))
            return data

        http.handler = handler
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            profiles = ProfileService({"codeforces": _CoachStubProfileProvider("codeforces")}, CacheStore(db=db))
            res = await AnalyticsService(http=http, profiles=profiles, db=db).build_autopsy("codeforces", "alice", "2000")
            self.assertEqual(res.metrics.solved_count, 1)
            self.assertEqual(res.metrics.next_unsolved_upsolve_target.problem_id, "2000C")
            self.assertEqual({c.problem_id for c in res.candidates}, {"2000C", "1901B", "1902C"})
        finally:
            await db.dispose()

    async def test_catalog_sync_and_deterministic_autopsy_math(self) -> None:
        http = _cf_http_double()
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            catalog_svc = CatalogService(http=http, db=db)
            sync1 = await catalog_svc.sync_catalog()
            self.assertEqual(sync1.codeforces_count, 5)
            self.assertEqual(sync1.atcoder_count, 1)
            self.assertEqual(sync1.total_upserted, 6)
            # Idempotent re-sync
            sync2 = await catalog_svc.sync_catalog()
            self.assertEqual(sync2.total_upserted, 6)

            profiles = ProfileService(
                {"codeforces": _CoachStubProfileProvider("codeforces", rating=1400)},
                CacheStore(db=db),
            )
            analytics = AnalyticsService(http=http, profiles=profiles, db=db)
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

    async def test_single_pass_sanitization_cache_short_circuit_and_five_per_day_limit(self) -> None:
        http = _cf_http_double()
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            await CatalogService(http=http, db=db).sync_catalog()
            profiles = ProfileService(
                {"codeforces": _CoachStubProfileProvider("codeforces", rating=1400)},
                CacheStore(db=db),
            )
            analytics = AnalyticsService(http=http, profiles=profiles, db=db)

            prompts_seen: List[str] = []

            async def hallucinated_once(prompt: str) -> _LLMCoachDraft:
                prompts_seen.append(prompt)
                return _hallucinated_draft()

            fake_llm = RunnableLambda(hallucinated_once).with_config(tags=["gemini"])
            coach = CoachService(analytics=analytics, db=db, llm=fake_llm)

            report = await coach.contest_review(
                platform_id="codeforces",
                handle="alice",
                contest_id="2000",
                account_id="user-1",
            )
            # Single LLM call + single post-check sanitize pass removes hallucinated links/IDs
            self.assertEqual(len(prompts_seen), 1)
            self.assertNotIn("alice", prompts_seen[0])
            self.assertEqual(report.provider, "gemini")
            self.assertEqual(len(report.seven_day_micro_plan), 7)
            self.assertIn("1901B", report.seven_day_micro_plan[2])
            self.assertIn("operation count", report.seven_day_micro_plan[1])
            self.assertNotIn("FAKE", " ".join(report.seven_day_micro_plan))
            self.assertEqual({c.problem_id for c in report.stretch_problems}, {"1901B", "1902C"})
            self.assertNotIn(report.immediate_upsolve, report.recommended_problems)
            self.assertFalse(report.cached)
            rec_urls = [r.url for r in report.stretch_problems]
            self.assertNotIn("https://evil.example.com/hallucinated", rec_urls)
            self.assertNotIn("https://codeforces.com/problemset/problem/9999/Z", rec_urls)
            self.assertIn("https://codeforces.com/problemset/problem/1901/B", rec_urls)
            self.assertIsNotNone(report.immediate_upsolve)
            self.assertEqual(report.immediate_upsolve.problem_id, "2000B")  # type: ignore[union-attr]

            # (a) Cache hit short-circuits before LLM (0 additional LLM calls) & bypasses daily quota
            cached = await coach.contest_review(
                platform_id="codeforces",
                handle="alice",
                contest_id="2000",
                account_id="user-1",
            )
            self.assertTrue(cached.cached)
            self.assertEqual(len(prompts_seen), 1)

            # Daily cap of 5 fresh uncached analyses enforces 429 on 6th fresh contest
            for cid in ("2001", "2002", "2003", "2004"):
                await coach.contest_review(
                    platform_id="codeforces",
                    handle="alice",
                    contest_id=cid,
                    account_id="user-1",
                )
            # A new worker and a different public handle must share the same account quota.
            coach = CoachService(analytics=analytics, db=db, llm=fake_llm)
            with self.assertRaises(RateLimitError) as ctx:
                await coach.contest_review(
                    platform_id="codeforces",
                    handle="bob",
                    contest_id="2005",
                    account_id="user-1",
                )
            self.assertIn("5 contest analyses per day", str(ctx.exception))
            public = await coach.contest_review(platform_id="codeforces", handle="alice", contest_id="2000")
            self.assertEqual(public.provider, "deterministic")
            self.assertFalse(public.cached)
            self.assertEqual(len(prompts_seen), 5)
            self.assertTrue((await coach.contest_review(
                account_id="user-1", platform_id="codeforces", handle="alice", contest_id="2000"
            )).cached)
        finally:
            await db.dispose()

    async def test_deterministic_fallback_persists_clean_and_gemini_429_groq_failover(self) -> None:
        http = _cf_http_double()
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            await CatalogService(http=http, db=db).sync_catalog()
            profiles = ProfileService(
                {"codeforces": _CoachStubProfileProvider("codeforces", rating=1400)},
                CacheStore(db=db),
            )
            analytics = AnalyticsService(http=http, profiles=profiles, db=db)

            async def always_hallucinate(_: str) -> _LLMCoachDraft:
                return _hallucinated_draft()

            capped_coach = CoachService(
                analytics=analytics,
                db=db,
                llm=RunnableLambda(always_hallucinate).with_config(tags=["gemini"]),
            )
            capped_report = await capped_coach.contest_review(
                account_id="user-1",
                platform_id="codeforces",
                handle="alice",
                contest_id="2000",
            )
            rec_urls = [r.url for r in capped_report.stretch_problems]
            self.assertNotIn("https://evil.example.com/hallucinated", rec_urls)
            self.assertNotIn("https://codeforces.com/problemset/problem/9999/Z", rec_urls)
            self.assertIn("https://codeforces.com/problemset/problem/1901/B", rec_urls)
            self.assertIsNotNone(capped_report.immediate_upsolve)
            self.assertEqual(capped_report.immediate_upsolve.problem_id, "2000B")  # type: ignore[union-attr]
            import json as _json
            async with db.session() as sess:
                row = (
                    await sess.execute(
                        select(AIReport).where(
                            AIReport.platform_id == "codeforces",
                            AIReport.handle == "alice",
                            AIReport.contest_id == "2000",
                        )
                    )
                ).scalar_one_or_none()
            self.assertIsNotNone(row)
            assert row is not None
            persisted = ContestCoachReport.model_validate(_json.loads(row.report_json))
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
                db=db,
                llm=failover_llm,
            )
            failover_report = await failover_coach.contest_review(
                account_id="user-1",
                platform_id="codeforces",
                handle="alice",
                contest_id="2001",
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
                for k in ("DATABASE_URL", "INTERNAL_CRON_SECRET", "CPT_LOCAL_SQLITE_URL", "GEMINI_API_KEY", "GROQ_API_KEY")
            }
            os.environ["DATABASE_URL"] = f"sqlite+aiosqlite:///{db_path}"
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
                    self.assertEqual(body["analysisVersion"], 3)
                    self.assertEqual(body["metrics"]["totalPenaltyMinutesLost"], 80)
                    self.assertEqual(body["metrics"]["attemptedCount"], 3)
                    self.assertAlmostEqual(body["metrics"]["solveAccuracyPct"], 20.0, places=1)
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
        self.assertEqual(m.solve_accuracy_pct, 66.7)
        self.assertEqual(m.wrong_submissions, 1)
        self.assertEqual(m.time_to_first_ac_minutes, 10.0)
        self.assertEqual(m.last_ac_minutes, 40.0)
        self.assertEqual(m.contest_duration_minutes, 120)

        # Older cached reports must regenerate with submission accuracy.
        http = _cf_http_double()
        db = Database("sqlite+aiosqlite:///:memory:")
        try:
            await bootstrap_schema(db.engine)
            await CatalogService(http=http, db=db).sync_catalog()
            profiles = ProfileService(
                {"codeforces": _CoachStubProfileProvider("codeforces", rating=1400)},
                CacheStore(db=db),
            )
            analytics = AnalyticsService(http=http, profiles=profiles, db=db)
            coach = CoachService(analytics=analytics, db=db)

            first = await coach.contest_review(account_id="user-1", platform_id="codeforces", handle="alice", contest_id="2000")
            self.assertEqual(first.analysis_version, 3)
            # Overwrite DB with legacy v1 report
            v1_stale = first.model_copy(update={"analysis_version": 1, "headline": "OLD STALE V1"})
            async with db.session() as sess:
                row = (
                    await sess.execute(
                        select(AIReport).where(
                            AIReport.platform_id == "codeforces",
                            AIReport.handle == "alice",
                            AIReport.contest_id == "2000",
                        )
                    )
                ).scalar_one()
                row.report_json = v1_stale.model_dump_json(by_alias=True)
                await sess.commit()

            regenerated = await coach.contest_review(account_id="user-1", platform_id="codeforces", handle="alice", contest_id="2000")
            self.assertFalse(regenerated.cached)
            self.assertEqual(regenerated.analysis_version, 3)
            self.assertNotEqual(regenerated.headline, "OLD STALE V1")
        finally:
            await db.dispose()
