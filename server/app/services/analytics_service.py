"""Deterministic contest autopsy & verified upsolve candidate selector (0 LLM calls)."""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Set, Tuple

from ..core.errors import BadRequestError, NotFoundError
from ..db.repositories import CatalogRepository, InMemoryCatalogRepository
from ..providers.base import HttpClient, validate_handle
from ..providers.codeforces import BASE as CF_BASE
from ..providers.leetcode import GRAPHQL as LC_GRAPHQL
from ..schemas.models import (
    ContestAutopsyMetrics,
    PlatformId,
    ProblemAttemptBreakdown,
    ProblemCandidate,
    TopicBandStat,
)
from .profile_service import ProfileService

log = logging.getLogger(__name__)

ATCODER_SUBMISSIONS_URL = "https://kenkoooo.com/atcoder/atcoder-api/v3/user/submissions"
ATCODER_PROBLEMS_URL = "https://kenkoooo.com/atcoder/resources/problems.json"

_PENALTY_MIN_BY_PLATFORM: Dict[str, int] = {
    "codeforces": 20,
    "codechef": 20,
    "atcoder": 5,
    "leetcode": 5,
}


def rating_band_for(rating: Optional[int]) -> str:
    if rating is None or rating <= 0:
        return "unrated"
    if rating < 1200:
        return "<1200"
    if rating < 1600:
        return "1200-1599"
    if rating < 2000:
        return "1600-1999"
    return "2000+"


@dataclass
class _ProblemSpec:
    problem_id: str
    index: str
    name: str
    rating: Optional[int]
    tags: List[str]
    url: str


@dataclass
class _SubmissionItem:
    problem_id: str
    index: str
    name: str
    rating: Optional[int]
    tags: List[str]
    url: str
    verdict: str
    is_ac: bool
    timestamp_sec: int


@dataclass
class AutopsyResult:
    metrics: ContestAutopsyMetrics
    candidates: List[ProblemCandidate] = field(default_factory=list)


def compute_autopsy_metrics(
    *,
    platform_id: PlatformId,
    handle: str,
    contest_id: str,
    contest_name: str,
    user_rating: int,
    contest_start_sec: Optional[int],
    contest_problems: List[_ProblemSpec],
    contest_submissions: List[_SubmissionItem],
    all_submissions: Optional[List[_SubmissionItem]] = None,
) -> ContestAutopsyMetrics:
    penalty_per_wrong = _PENALTY_MIN_BY_PLATFORM.get(platform_id, 10)
    ordered_specs: Dict[str, _ProblemSpec] = {p.problem_id: p for p in contest_problems}

    # Include any submitted contest problem missing from problem list
    for sub in contest_submissions:
        if sub.problem_id not in ordered_specs:
            ordered_specs[sub.problem_id] = _ProblemSpec(
                problem_id=sub.problem_id,
                index=sub.index,
                name=sub.name,
                rating=sub.rating,
                tags=list(sub.tags),
                url=sub.url,
            )

    subs_by_problem: Dict[str, List[_SubmissionItem]] = {}
    for sub in sorted(contest_submissions, key=lambda s: s.timestamp_sec):
        subs_by_problem.setdefault(sub.problem_id, []).append(sub)

    start_sec = contest_start_sec
    if start_sec is None and contest_submissions:
        start_sec = min(s.timestamp_sec for s in contest_submissions)

    first_ac_sec: Optional[int] = None
    breakdown: List[ProblemAttemptBreakdown] = []
    total_penalty_lost = 0
    solved_count = 0
    next_unsolved: Optional[ProblemCandidate] = None

    for spec in ordered_specs.values():
        subs = subs_by_problem.get(spec.problem_id, [])
        solved = False
        wrong_count = 0
        ac_sec: Optional[int] = None
        verdicts: List[str] = []

        for s in subs:
            verdicts.append(s.verdict)
            if s.is_ac:
                if not solved:
                    solved = True
                    ac_sec = s.timestamp_sec
                    if first_ac_sec is None or s.timestamp_sec < first_ac_sec:
                        first_ac_sec = s.timestamp_sec
                break
            elif s.verdict.upper() != "COMPILATION_ERROR":
                wrong_count += 1

        if solved:
            solved_count += 1
        elif next_unsolved is None:
            next_unsolved = ProblemCandidate(
                platform_id=platform_id,
                problem_id=spec.problem_id,
                name=spec.name,
                rating=spec.rating,
                tags=list(spec.tags),
                url=spec.url,
            )

        penalty_lost = wrong_count * penalty_per_wrong
        total_penalty_lost += penalty_lost
        time_to_ac = (
            round(max(0.0, (ac_sec - start_sec) / 60.0), 1)
            if (ac_sec is not None and start_sec is not None)
            else None
        )
        breakdown.append(
            ProblemAttemptBreakdown(
                problem_id=spec.problem_id,
                index=spec.index,
                name=spec.name,
                rating=spec.rating,
                tags=list(spec.tags),
                url=spec.url,
                solved=solved,
                attempts=len(subs),
                wrong_submissions=wrong_count,
                verdicts=verdicts,
                time_to_ac_minutes=time_to_ac,
                penalty_minutes_lost=penalty_lost,
            )
        )

    time_to_first_ac = (
        round(max(0.0, (first_ac_sec - start_sec) / 60.0), 1)
        if (first_ac_sec is not None and start_sec is not None)
        else None
    )

    # Topic accuracy matrix over user's submission history (or contest submissions)
    matrix_source = all_submissions if all_submissions else contest_submissions
    # Aggregate per (problem_id) -> solved?, wrong_attempts, tags, rating
    prob_stats: Dict[str, Tuple[bool, int, List[str], Optional[int]]] = {}
    for sub in sorted(matrix_source, key=lambda s: s.timestamp_sec):
        solved_prev, wrong_prev, tags, rating = prob_stats.get(
            sub.problem_id, (False, 0, list(sub.tags), sub.rating)
        )
        if solved_prev:
            continue
        if sub.is_ac:
            prob_stats[sub.problem_id] = (True, wrong_prev, tags or list(sub.tags), rating or sub.rating)
        else:
            prob_stats[sub.problem_id] = (False, wrong_prev + 1, tags or list(sub.tags), rating or sub.rating)

    band_agg: Dict[Tuple[str, str], List[int]] = {}  # (tag, band) -> [attempted, solved, wrong]
    tag_totals: Dict[str, List[int]] = {}  # tag -> [attempted, solved, wrong]
    for is_solved, wrongs, tags, rating in prob_stats.values():
        band = rating_band_for(rating)
        for tag in tags or ["general"]:
            rec = band_agg.setdefault((tag, band), [0, 0, 0])
            rec[0] += 1
            rec[1] += 1 if is_solved else 0
            rec[2] += wrongs

            trec = tag_totals.setdefault(tag, [0, 0, 0])
            trec[0] += 1
            trec[1] += 1 if is_solved else 0
            trec[2] += wrongs

    matrix = [
        TopicBandStat(
            tag=tag,
            rating_band=band,
            attempted=vals[0],
            solved=vals[1],
            wrong_attempts=vals[2],
            accuracy_pct=round((vals[1] / vals[0]) * 100.0, 1) if vals[0] else 0.0,
        )
        for (tag, band), vals in sorted(
            band_agg.items(),
            key=lambda kv: (kv[1][1] / max(1, kv[1][0]), -kv[1][2], kv[0][0]),
        )
    ]

    weakest_tags = [
        tag
        for tag, vals in sorted(
            tag_totals.items(),
            key=lambda kv: (kv[1][1] / max(1, kv[1][0]), -kv[1][2], kv[0]),
        )
        if tag != "general"
    ][:5]

    return ContestAutopsyMetrics(
        platform_id=platform_id,
        handle=handle,
        contest_id=contest_id,
        contest_name=contest_name,
        user_rating=user_rating,
        solved_count=solved_count,
        total_problems=len(breakdown),
        time_to_first_ac_minutes=time_to_first_ac,
        total_penalty_minutes_lost=total_penalty_lost,
        next_unsolved_upsolve_target=next_unsolved,
        weakest_tags=weakest_tags,
        topic_accuracy_matrix=matrix[:20],
        problem_breakdown=breakdown,
    )


class AnalyticsService:
    def __init__(
        self,
        *,
        http: HttpClient,
        profiles: ProfileService,
        catalog_repo: CatalogRepository | InMemoryCatalogRepository,
    ):
        self._http = http
        self._profiles = profiles
        self._catalog = catalog_repo

    async def build_autopsy(
        self,
        platform_id: PlatformId,
        handle: str,
        contest_id: str,
    ) -> AutopsyResult:
        clean_handle = validate_handle(handle)
        clean_cid = contest_id.strip()
        if not clean_cid:
            raise BadRequestError("contest_id must not be empty")

        user_rating = 1200
        try:
            prof = await self._profiles.profile(platform_id, clean_handle)
            if prof.rating > 0:
                user_rating = prof.rating
        except Exception:
            pass

        solved_ids: Set[str] = set()
        if platform_id == "codeforces":
            contest_name, start_sec, specs, contest_subs, all_subs = await self._fetch_codeforces(
                clean_handle, clean_cid, solved_ids
            )
        elif platform_id == "atcoder":
            contest_name, start_sec, specs, contest_subs, all_subs = await self._fetch_atcoder(
                clean_handle, clean_cid, solved_ids
            )
        elif platform_id == "leetcode":
            contest_name, start_sec, specs, contest_subs, all_subs = await self._fetch_leetcode(
                clean_handle, clean_cid, solved_ids
            )
        else:
            raise BadRequestError(f"Contest autopsy is not supported for platform '{platform_id}'")

        metrics = compute_autopsy_metrics(
            platform_id=platform_id,
            handle=clean_handle,
            contest_id=clean_cid,
            contest_name=contest_name,
            user_rating=user_rating,
            contest_start_sec=start_sec,
            contest_problems=specs,
            contest_submissions=contest_subs,
            all_submissions=all_subs,
        )

        # Query catalog for 3-5 verified problems matching [user_rating, user_rating + 200]
        target_min = max(800, user_rating) if user_rating > 0 else 1000
        target_max = target_min + 200
        candidates = await self._catalog.find_candidates(
            platform_id,
            min_rating=target_min,
            max_rating=target_max,
            target_tags=metrics.weakest_tags,
            exclude_ids=solved_ids,
            limit=5,
        )
        if metrics.next_unsolved_upsolve_target is not None:
            next_up = metrics.next_unsolved_upsolve_target
            if all(c.url != next_up.url for c in candidates):
                candidates = [next_up, *candidates[:4]]

        return AutopsyResult(metrics=metrics, candidates=candidates[:5])

    async def _fetch_codeforces(
        self, handle: str, contest_id: str, solved_ids: Set[str]
    ) -> Tuple[str, Optional[int], List[_ProblemSpec], List[_SubmissionItem], List[_SubmissionItem]]:
        try:
            cid_num = int(contest_id)
        except ValueError as exc:
            raise BadRequestError("Codeforces contest_id must be numeric") from exc

        status_res = await self._http.get_json(
            f"{CF_BASE}/user.status",
            params={"handle": handle, "from": 1, "count": 1000},
        )
        if status_res.get("status") != "OK":
            raise NotFoundError(f"Could not fetch Codeforces submissions for '{handle}'")
        raw_subs: List[Dict[str, Any]] = status_res.get("result") or []

        contest_name = f"Codeforces Contest {contest_id}"
        start_sec: Optional[int] = None
        specs: List[_ProblemSpec] = []

        try:
            standings = await self._http.get_json(
                f"{CF_BASE}/contest.standings",
                params={"contestId": cid_num, "from": 1, "count": 1, "showUnofficial": "true"},
            )
            if standings.get("status") == "OK":
                res = standings.get("result") or {}
                contest_obj = res.get("contest") or {}
                contest_name = contest_obj.get("name") or contest_name
                if contest_obj.get("startTimeSeconds") is not None:
                    start_sec = int(contest_obj["startTimeSeconds"])
                for p in res.get("problems") or []:
                    idx = str(p.get("index") or "")
                    pid = f"{cid_num}{idx}"
                    specs.append(
                        _ProblemSpec(
                            problem_id=pid,
                            index=idx,
                            name=str(p.get("name") or pid),
                            rating=p.get("rating") if isinstance(p.get("rating"), int) else None,
                            tags=[str(t) for t in (p.get("tags") or [])],
                            url=f"https://codeforces.com/contest/{cid_num}/problem/{idx}",
                        )
                    )
        except Exception as exc:
            log.debug("Codeforces contest.standings fallback for %s: %r", contest_id, exc)

        contest_subs: List[_SubmissionItem] = []
        all_subs: List[_SubmissionItem] = []
        for s in raw_subs:
            prob = s.get("problem") or {}
            p_cid = prob.get("contestId")
            idx = str(prob.get("index") or "")
            if p_cid is None or not idx:
                continue
            pid = f"{p_cid}{idx}"
            verdict = str(s.get("verdict") or "UNKNOWN")
            is_ac = verdict == "OK"
            if is_ac:
                solved_ids.add(pid)
            item = _SubmissionItem(
                problem_id=pid,
                index=idx,
                name=str(prob.get("name") or pid),
                rating=prob.get("rating") if isinstance(prob.get("rating"), int) else None,
                tags=[str(t) for t in (prob.get("tags") or [])],
                url=f"https://codeforces.com/contest/{p_cid}/problem/{idx}",
                verdict=verdict,
                is_ac=is_ac,
                timestamp_sec=int(s.get("creationTimeSeconds") or 0),
            )
            all_subs.append(item)
            if str(p_cid) == str(cid_num):
                # Prefer official/contest submissions when contest window known; include all contest attempts
                contest_subs.append(item)

        return contest_name, start_sec, specs, contest_subs, all_subs

    async def _fetch_atcoder(
        self, handle: str, contest_id: str, solved_ids: Set[str]
    ) -> Tuple[str, Optional[int], List[_ProblemSpec], List[_SubmissionItem], List[_SubmissionItem]]:
        raw_subs = await self._http.get_json(
            ATCODER_SUBMISSIONS_URL,
            params={"user": handle, "from_second": 0},
        )
        if not isinstance(raw_subs, list):
            raw_subs = []

        specs: List[_ProblemSpec] = []
        try:
            all_probs = await self._http.get_json(ATCODER_PROBLEMS_URL)
            if isinstance(all_probs, list):
                for p in all_probs:
                    if p.get("contest_id") == contest_id:
                        pid = str(p.get("id") or "")
                        idx = str(p.get("problem_index") or pid.rsplit("_", 1)[-1].upper())
                        specs.append(
                            _ProblemSpec(
                                problem_id=pid,
                                index=idx,
                                name=str(p.get("title") or p.get("name") or pid),
                                rating=None,
                                tags=[],
                                url=f"https://atcoder.jp/contests/{contest_id}/tasks/{pid}",
                            )
                        )
        except Exception:
            pass

        contest_subs: List[_SubmissionItem] = []
        all_subs: List[_SubmissionItem] = []
        for s in raw_subs:
            pid = str(s.get("problem_id") or "")
            p_cid = str(s.get("contest_id") or "")
            if not pid:
                continue
            verdict = str(s.get("result") or "UNKNOWN")
            is_ac = verdict == "AC"
            if is_ac:
                solved_ids.add(pid)
            item = _SubmissionItem(
                problem_id=pid,
                index=pid.rsplit("_", 1)[-1].upper(),
                name=pid,
                rating=None,
                tags=[],
                url=f"https://atcoder.jp/contests/{p_cid}/tasks/{pid}",
                verdict=verdict,
                is_ac=is_ac,
                timestamp_sec=int(s.get("epoch_second") or 0),
            )
            all_subs.append(item)
            if p_cid == contest_id:
                contest_subs.append(item)

        return f"AtCoder {contest_id.upper()}", None, specs, contest_subs, all_subs

    async def _fetch_leetcode(
        self, handle: str, contest_id: str, solved_ids: Set[str]
    ) -> Tuple[str, Optional[int], List[_ProblemSpec], List[_SubmissionItem], List[_SubmissionItem]]:
        query = """
        query recentSubs($username: String!, $limit: Int!) {
          recentSubmissionList(username: $username, limit: $limit) {
            title
            titleSlug
            statusDisplay
            timestamp
          }
        }
        """
        data = await self._http.post_json(
            LC_GRAPHQL,
            json={"query": query, "variables": {"username": handle, "limit": 40}},
            headers={"Referer": "https://leetcode.com"},
        )
        rows = (data.get("data") or {}).get("recentSubmissionList") or []
        subs: List[_SubmissionItem] = []
        for idx, row in enumerate(rows):
            slug = str(row.get("titleSlug") or "")
            if not slug:
                continue
            status = str(row.get("statusDisplay") or "Unknown")
            is_ac = status == "Accepted"
            if is_ac:
                solved_ids.add(slug)
            subs.append(
                _SubmissionItem(
                    problem_id=slug,
                    index=str(idx + 1),
                    name=str(row.get("title") or slug),
                    rating=None,
                    tags=[],
                    url=f"https://leetcode.com/problems/{slug}/",
                    verdict=status,
                    is_ac=is_ac,
                    timestamp_sec=int(row.get("timestamp") or 0),
                )
            )
        return f"LeetCode {contest_id}", None, [], subs[:4], subs
