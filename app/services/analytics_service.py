"""Deterministic contest autopsy & verified upsolve candidate selector (0 LLM calls)."""

from __future__ import annotations

import logging
import re
from collections import Counter, defaultdict
from statistics import median
from time import time
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Set, Tuple

from ..core.errors import BadRequestError, NotFoundError
from ..db.repositories import CatalogRepository
from ..providers.base import HttpClient, validate_handle
from ..providers.codeforces import BASE as CF_BASE
from ..schemas.models import (
    CoachSignals,
    ContestAutopsyMetrics,
    ContestResult,
    PerformanceTrend,
    PlatformId,
    ProblemAttemptBreakdown,
    ProblemCandidate,
    TopicBandStat,
    TopicSummary,
)
from .profile_service import ProfileService
from .catalog_service import practice_pool, verified_link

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
    contest_id: Optional[str] = None
    mode: str = ""  # Unknown participation must never count as practice.


DAY = 86400
TIER_TOPICS = {
    "beginner": {"implementation", "math", "sortings", "sorting", "greedy"},
    "intermediate": {"binary search", "two pointers", "prefix sums", "graphs", "dfs and similar", "bfs", "dp"},
    "advanced": {"trees", "dp", "advanced dp", "constructive algorithms", "data structures", "segment trees"},
}


def compute_signals(submissions: List[_SubmissionItem], rating: int, now: int,
                    rounds: Dict[str, Tuple[int, List[str]]]) -> CoachSignals:
    """Compare known live and practice attempts. rounds maps IDs to end time and ordered problems."""
    tier = "beginner" if rating < 1200 else "intermediate" if rating < 1600 else "advanced"
    rows = sorted((s for s in submissions if 0 < s.timestamp_sec <= now), key=lambda s: s.timestamp_sec)
    cutoff = now - 60 * DAY
    recent = [s for s in rows if s.timestamp_sec >= cutoff]
    ids = list(dict.fromkeys(s.contest_id for s in reversed(recent) if s.mode == "live" and s.contest_id))[:8]
    low = len(recent) < 10 or len(ids) < 2
    result = CoachSignals(
        tier=tier, recent_submissions=len(recent), recent_contests=len(ids), low_data_mode=low,
        reason=(f"Last 60 days: {len(recent)} submissions and {len(ids)} verified live contests. "
                "We need 10 submissions and 2 contests to identify patterns.") if low else "",
    )
    if low:
        return result

    ratings = {"practice": {}, "live": {}}
    attempts = Counter()
    solved = set()
    samples = defaultdict(lambda: [[], []])
    problems = {}
    for s in rows:
        if s.mode == "live" and s.contest_id not in ids and s.timestamp_sec >= cutoff:
            continue
        if s.timestamp_sec >= cutoff:
            if s.is_ac and s.rating and s.mode in ratings:
                ratings[s.mode].setdefault(s.problem_id, s.rating)
            attempts[s.problem_id] += 1
            if attempts[s.problem_id] <= 2:
                result.early_attempts += 1
                result.early_wrong_answers += int(s.verdict in {"WRONG_ANSWER", "WA", "Wrong Answer"})
        if s.is_ac:
            solved.add(s.problem_id)
        problems[s.problem_id] = s
    result.timeouts = sum(s.verdict in {"TIME_LIMIT_EXCEEDED", "TLE", "Time Limit Exceeded"} for s in recent)
    for pid, s in problems.items():
        for tag in set(s.tags) & TIER_TOPICS[tier]:
            samples[tag][int(s.timestamp_sec >= cutoff)].append(int(pid not in solved))
    # Normalize each window independently so a long archive cannot drown out recent work.
    for tag, (old, new) in samples.items():
        if new and sum(new):
            result.topic_scores[tag] = round(.75 * sum(new) / len(new) + .25 * sum(old) / max(1, len(old)), 3)
    if ratings["practice"]:
        result.practice_median = median(ratings["practice"].values())
    if ratings["live"]:
        result.contest_median = median(ratings["live"].values())
    if (result.practice_median is not None and result.contest_median is not None
            and result.practice_median - result.contest_median >= 150):
        result.flags.append("contest_execution_gap")
    if result.early_wrong_answers >= max(2, .3 * result.early_attempts):
        result.flags.extend(["high_wa_rate", "edge_case_and_dry_run_issues"])
    if result.timeouts >= max(2, .2 * len(recent)):
        result.flags.append("complexity_estimation_issues")

    for cid in ids:
        if cid not in rounds:
            continue
        end, ordered = rounds[cid]
        if end + 7 * DAY > now:
            continue
        live_solves = {s.problem_id for s in recent if s.contest_id == cid and s.mode == "live" and s.is_ac}
        target = next((pid for pid in ordered if pid not in live_solves), None)
        if target:
            result.eligible_contests += 1
            result.upsolved += int(any(s.problem_id == target and s.is_ac and end < s.timestamp_sec <= end + 7 * DAY
                                       for s in recent))
    if result.eligible_contests:
        result.upsolving_ratio = round(result.upsolved / result.eligible_contests, 3)
    if result.eligible_contests >= 2 and result.upsolved <= .1 * result.eligible_contests:
        result.flags.append("low_upsolving")
    return result


@dataclass
class AutopsyResult:
    metrics: ContestAutopsyMetrics
    candidates: List[ProblemCandidate] = field(default_factory=list)
    candidate_reasons: Dict[str, str] = field(default_factory=dict)


def _compute_contest_submission_stats(
    subs: List[_SubmissionItem],
) -> Tuple[int, int]:
    """Return (solved_count, wrong_submissions) from a contest's submissions."""
    by_prob: Dict[str, List[_SubmissionItem]] = {}
    for s in sorted(subs, key=lambda x: x.timestamp_sec):
        by_prob.setdefault(s.problem_id, []).append(s)

    solved = 0
    wrongs = 0
    for prob_subs in by_prob.values():
        prob_solved = False
        for s in prob_subs:
            if s.is_ac:
                prob_solved = True
                break
            if s.verdict.upper() != "COMPILATION_ERROR":
                wrongs += 1
        if prob_solved:
            solved += 1
    return solved, wrongs


def _build_performance_trend(
    *,
    contest_id: str,
    contest_name: str,
    solved_count: int,
    wrong_submissions: int,
    history: List[ContestResult],
    all_submissions: List[_SubmissionItem],
) -> Optional[PerformanceTrend]:
    if not history:
        return None

    clean_cid = contest_id.strip().lower()
    clean_name = contest_name.strip().lower()
    match_idx: Optional[int] = None
    for idx, entry in enumerate(history):
        if entry.contest_id and entry.contest_id.strip().lower() == clean_cid:
            match_idx = idx
            break
        if entry.event and entry.event.strip().lower() == clean_name:
            match_idx = idx
            break

    if match_idx is None:
        return None

    current_entry = history[match_idx]
    if match_idx + 1 >= len(history):
        return PerformanceTrend(
            tier="First round",
            is_first_contest=True,
            summary="First rated contest on record — this round sets your baseline.",
        )

    prev_entry = history[match_idx + 1]
    prev_cid = prev_entry.contest_id.strip() if prev_entry.contest_id else None
    delta_rating = current_entry.rating_change

    prev_solved: Optional[int] = None
    delta_solved: Optional[int] = None
    delta_wrongs: Optional[int] = None

    if prev_cid:
        prev_subs = [
            s
            for s in all_submissions
            if s.mode in {"", "live"} and s.contest_id and s.contest_id.strip().lower() == prev_cid.lower()
        ]
        if prev_subs:
            prev_solved, prev_wrongs = _compute_contest_submission_stats(prev_subs)
            delta_solved = solved_count - prev_solved
            delta_wrongs = wrong_submissions - prev_wrongs

    if (delta_solved is not None and delta_solved >= 2) or (
        delta_rating is not None and delta_rating >= 50
    ):
        tier = "Exceptional"
    elif (
        (delta_solved is not None and delta_solved > 0)
        or (
            delta_solved == 0
            and delta_wrongs is not None
            and delta_wrongs <= -2
        )
        or (delta_rating is not None and delta_rating >= 15)
    ):
        tier = "Better than last round"
    elif (
        (delta_solved is not None and delta_solved < 0)
        or (delta_wrongs is not None and delta_wrongs >= 2)
        or (delta_rating is not None and delta_rating <= -15)
    ):
        tier = "Slightly lagged"
    else:
        tier = "On par"

    prev_label = prev_entry.event or (f"Contest #{prev_cid}" if prev_cid else "your previous round")
    details: List[str] = []
    if prev_solved is not None and delta_solved is not None:
        if delta_solved > 0:
            details.append(f"up from {prev_solved} solved in {prev_label}")
        elif delta_solved < 0:
            details.append(f"{solved_count} vs {prev_solved} solved in {prev_label}")
        else:
            details.append(f"matched {prev_solved} solved from {prev_label}")
    else:
        details.append(f"vs {prev_label}")

    if delta_wrongs is not None and delta_wrongs != 0:
        fewer_or_more = "fewer" if delta_wrongs < 0 else "more"
        count = abs(delta_wrongs)
        noun = "wrong try" if count == 1 else "wrong tries"
        details.append(f"{count} {fewer_or_more} {noun}")

    if delta_rating is not None:
        sign = "+" if delta_rating >= 0 else ""
        details.append(f"{sign}{delta_rating} rating")

    summary = "; ".join(details)
    if summary:
        summary = summary[0].upper() + summary[1:] + "."

    return PerformanceTrend(
        tier=tier,  # type: ignore[arg-type]
        is_first_contest=False,
        previous_contest_id=prev_cid,
        previous_contest_name=prev_entry.event,
        previous_solved_count=prev_solved,
        delta_solved=delta_solved,
        delta_rating=delta_rating,
        delta_wrong_submissions=delta_wrongs,
        summary=summary,
    )


def compute_autopsy_metrics(
    *,
    platform_id: PlatformId,
    handle: str,
    contest_id: str,
    contest_name: str,
    user_rating: int,
    contest_start_sec: Optional[int],
    contest_duration_minutes: Optional[int] = None,
    contest_problems: List[_ProblemSpec],
    contest_submissions: List[_SubmissionItem],
    all_submissions: Optional[List[_SubmissionItem]] = None,
    performance_trend: Optional[PerformanceTrend] = None,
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

    first_ac_sec: Optional[int] = None
    last_ac_sec: Optional[int] = None
    breakdown: List[ProblemAttemptBreakdown] = []
    total_penalty_lost = 0
    total_wrong_submissions = 0
    solved_count = 0
    attempted_count = 0
    first_failed_attempted: Optional[ProblemCandidate] = None
    first_untouched_unsolved: Optional[ProblemCandidate] = None

    for spec in ordered_specs.values():
        subs = subs_by_problem.get(spec.problem_id, [])
        if subs:
            attempted_count += 1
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
                    if last_ac_sec is None or s.timestamp_sec > last_ac_sec:
                        last_ac_sec = s.timestamp_sec
                break
            elif s.verdict.upper() != "COMPILATION_ERROR":
                wrong_count += 1

        if solved:
            solved_count += 1
        else:
            cand = ProblemCandidate(
                platform_id=platform_id,
                problem_id=spec.problem_id,
                name=spec.name,
                rating=spec.rating,
                tags=list(spec.tags),
                url=spec.url,
            )
            if wrong_count > 0 and first_failed_attempted is None:
                first_failed_attempted = cand
            elif first_untouched_unsolved is None:
                first_untouched_unsolved = cand

        penalty_lost = wrong_count * penalty_per_wrong
        total_penalty_lost += penalty_lost
        total_wrong_submissions += wrong_count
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

    next_unsolved = first_failed_attempted or first_untouched_unsolved

    time_to_first_ac = (
        round(max(0.0, (first_ac_sec - start_sec) / 60.0), 1)
        if (first_ac_sec is not None and start_sec is not None)
        else None
    )
    time_to_last_ac = (
        round(max(0.0, (last_ac_sec - start_sec) / 60.0), 1)
        if (last_ac_sec is not None and start_sec is not None)
        else None
    )
    solve_accuracy_pct = (
        round((solved_count / attempted_count) * 100.0, 1)
        if attempted_count > 0
        else None
    )

    # Topic accuracy matrix over user's submission history (or contest submissions)
    matrix_source = all_submissions if all_submissions else contest_submissions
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

    band_agg: Dict[Tuple[str, str], List[int]] = {}
    tag_totals: Dict[str, List[int]] = {}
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

    summaries = []
    for tag, (attempted, solved, wrongs) in sorted(tag_totals.items()):
        pct = 100 * solved / attempted
        summaries.append(TopicSummary(
            tag=tag, rating_band="all levels", attempted=attempted, solved=solved,
            wrong_attempts=wrongs, accuracy_pct=round(pct, 1),
            mastery="strong" if pct >= 70 else "medium" if pct >= 45 else "building",
        ))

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
        attempted_count=attempted_count,
        solve_accuracy_pct=solve_accuracy_pct,
        wrong_submissions=total_wrong_submissions,
        time_to_first_ac_minutes=time_to_first_ac,
        last_ac_minutes=time_to_last_ac,
        contest_duration_minutes=contest_duration_minutes,
        total_penalty_minutes_lost=total_penalty_lost,
        performance_trend=performance_trend,
        next_unsolved_upsolve_target=next_unsolved,
        weakest_tags=weakest_tags,
        topic_summary=summaries,
        topic_accuracy_matrix=matrix[:20],
        problem_breakdown=breakdown,
    )


class AnalyticsService:
    def __init__(
        self,
        *,
        http: HttpClient,
        profiles: ProfileService,
        catalog_repo: CatalogRepository,
    ):
        self._http = http
        self._profiles = profiles
        self._catalog = catalog_repo

    async def resolve_contest(self, platform: PlatformId, handle: str, key: str) -> str:
        """Resolve legacy history selections before cache lookup. Bare CF numbers remain IDs."""
        if platform == "leetcode" and key.isdigit():
            return f"weekly-contest-{key}"
        if not key.startswith(("history:", "event:", "#")):
            return key
        history = await self._profiles.contest_history(platform, validate_handle(handle), limit=100)
        if key.startswith("#"):
            if platform != "codeforces" or not key[1:].isdigit():
                raise BadRequestError("Use # followed by the Codeforces round number.")
            pattern = re.compile(r"\bround\s*#?\s*" + re.escape(key[1:]) + r"\b", re.I)
            matches = [r for r in history if pattern.search(r.event)]
        elif key.startswith("history:"):
            matches = [r for r in history if r.date and str(int(r.date.timestamp())) == key[8:]]
        else:
            matches = [r for r in history if r.event == key[6:]]
        if len(matches) != 1:
            raise BadRequestError("Could not identify one contest. Select a specific round from history.")
        if matches[0].contest_id:
            return matches[0].contest_id
        if platform == "leetcode":
            return key
        raise BadRequestError("Contest details are missing from the platform. Refresh your history.")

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

        user_rating = 0
        try:
            prof = await self._profiles.profile(platform_id, clean_handle)
            if prof.rating > 0:
                user_rating = prof.rating
        except Exception:
            pass

        solved_ids: Set[str] = set()
        rounds: Dict[str, Tuple[int, List[str]]] = {}
        if platform_id == "codeforces":
            contest_name, start_sec, duration_min, specs, contest_subs, all_subs = (
                await self._fetch_codeforces(clean_handle, clean_cid, solved_ids)
            )
        elif platform_id == "atcoder":
            contest_name, start_sec, duration_min, specs, contest_subs, all_subs = (
                await self._fetch_atcoder(clean_handle, clean_cid, solved_ids, rounds)
            )
        elif platform_id == "leetcode":
            return await self._leetcode_round(clean_handle, clean_cid, user_rating)
        else:
            raise BadRequestError(f"Contest analysis is not supported for platform '{platform_id}'")

        metrics = compute_autopsy_metrics(
            platform_id=platform_id,
            handle=clean_handle,
            contest_id=clean_cid,
            contest_name=contest_name,
            user_rating=user_rating,
            contest_start_sec=start_sec,
            contest_duration_minutes=duration_min,
            contest_problems=specs,
            contest_submissions=contest_subs,
            all_submissions=all_subs,
        )

        # Previous rated contest comparison on same platform
        history: List[ContestResult] = []
        try:
            history = await self._profiles.contest_history(platform_id, clean_handle, limit=30)
        except Exception as exc:
            log.debug("Previous contest history unavailable for %s/%s: %r", platform_id, clean_handle, exc)

        trend = _build_performance_trend(
            contest_id=clean_cid,
            contest_name=metrics.contest_name,
            solved_count=metrics.solved_count,
            wrong_submissions=metrics.wrong_submissions,
            history=history,
            all_submissions=all_subs,
        )
        if trend is not None:
            metrics = metrics.model_copy(update={"performance_trend": trend})

        now = int(time())
        if start_sec and duration_min and specs:
            rounds[clean_cid] = (start_sec + duration_min * 60, [p.problem_id for p in specs])
        if platform_id == "codeforces" and sum(s.timestamp_sec >= now - 60 * DAY for s in all_subs) >= 10:
            await self._recent_rounds(all_subs, now, rounds)
        signals = compute_signals(all_subs, user_rating, now, rounds)
        metrics.signals = signals
        metrics.weakest_tags = sorted(
            (tag for tag, score in signals.topic_scores.items() if score > 0),
            key=lambda tag: (-signals.topic_scores[tag], tag),
        )[:3]

        # The contest retry is separate from the rating-filtered practice pool.
        retry = metrics.next_unsolved_upsolve_target
        if retry and (retry.problem_id in solved_ids or not verified_link(retry)
                      or (signals.tier == "beginner" and retry.rating and retry.rating > max(1100, user_rating + 250))):
            metrics.next_unsolved_upsolve_target = retry = None
        exclude = solved_ids | ({retry.problem_id} if retry else set())
        chosen = await practice_pool(self._catalog, platform_id, user_rating, metrics.weakest_tags, exclude)
        reasons = {}
        if retry:
            reasons[retry.url] = "Retry this unsolved contest problem before reading the editorial."
        for candidate in chosen:
            topic = next((tag for tag in metrics.weakest_tags if tag in candidate.tags), None)
            if topic:
                reasons[candidate.url] = f"Test your {topic} approach on a {candidate.rating}-rated problem."
            else:
                reasons[candidate.url] = f"Try this {candidate.rating}-rated task and check the largest input before submitting."

        return AutopsyResult(metrics=metrics, candidates=chosen, candidate_reasons=reasons)

    async def _recent_rounds(self, rows: List[_SubmissionItem], now: int,
                             rounds: Dict[str, Tuple[int, List[str]]]) -> None:
        # Only request completed rounds with a full week of follow-up available.
        ids = dict.fromkeys(s.contest_id for s in sorted(rows, key=lambda s: -s.timestamp_sec)
                            if s.mode == "live" and now - 60 * DAY <= s.timestamp_sec <= now - 7 * DAY)
        for cid in list(ids)[:5]:
            if not cid or cid in rounds:
                continue
            try:
                data = await self._http.get_json(f"{CF_BASE}/contest.standings", params={
                    "contestId": int(cid), "from": 1, "count": 1,
                })
                body = data["result"]
                contest = body["contest"]
                if str(contest["id"]) == cid:
                    end = contest["startTimeSeconds"] + contest["durationSeconds"]
                    rounds[cid] = (end, [cid + p["index"] for p in body["problems"]])
            except Exception:
                log.debug("Skipping unavailable round %s", cid)

    async def _fetch_codeforces(
        self, handle: str, contest_id: str, solved_ids: Set[str]
    ) -> Tuple[
        str,
        Optional[int],
        Optional[int],
        List[_ProblemSpec],
        List[_SubmissionItem],
        List[_SubmissionItem],
    ]:
        try:
            cid_num = int(contest_id)
        except ValueError as exc:
            raise BadRequestError("Codeforces contest_id must be numeric") from exc

        status_res = await self._http.get_json(
            f"{CF_BASE}/user.status",
            params={"handle": handle, "from": 1},
        )
        if status_res.get("status") != "OK":
            raise NotFoundError(f"Could not fetch Codeforces submissions for '{handle}'")
        raw_subs: List[Dict[str, Any]] = status_res.get("result") or []

        contest_name = f"Codeforces Contest {contest_id}"
        start_sec: Optional[int] = None
        duration_min: Optional[int] = None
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
                raw_dur = contest_obj.get("durationSeconds")
                if isinstance(raw_dur, (int, float)) and raw_dur > 0:
                    duration_min = int(raw_dur) // 60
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

        contest_live_subs: List[_SubmissionItem] = []
        contest_all_subs: List[_SubmissionItem] = []
        all_subs: List[_SubmissionItem] = []
        live_types = {"CONTESTANT", "OUT_OF_COMPETITION"}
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
            participant_type = str((s.get("author") or {}).get("participantType") or "")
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
                contest_id=str(p_cid),
                mode=("live" if participant_type in {"CONTESTANT", "OUT_OF_COMPETITION"}
                      else "practice" if participant_type == "PRACTICE" else participant_type.lower()),
            )
            all_subs.append(item)
            if str(p_cid) == str(cid_num):
                if not participant_type:
                    contest_all_subs.append(item)
                if participant_type in live_types:
                    contest_live_subs.append(item)

        if not specs and not contest_live_subs and not contest_all_subs:
            raise NotFoundError("No contest or live submissions found for this ID")
        contest_subs = contest_live_subs if contest_live_subs else contest_all_subs
        return contest_name, start_sec, duration_min, specs, contest_subs, all_subs

    async def _fetch_atcoder(
        self, handle: str, contest_id: str, solved_ids: Set[str], rounds: Dict[str, Tuple[int, List[str]]]
    ) -> Tuple[
        str,
        Optional[int],
        Optional[int],
        List[_ProblemSpec],
        List[_SubmissionItem],
        List[_SubmissionItem],
    ]:
        raw_subs = []
        cursor = 0
        while True:
            page = await self._http.get_json(ATCODER_SUBMISSIONS_URL, params={"user": handle, "from_second": cursor})
            if not isinstance(page, list):
                raise NotFoundError("AtCoder submission history unavailable")
            raw_subs.extend(page)
            if len(page) < 500:
                break
            next_cursor = max(s["epoch_second"] for s in page) + 1
            if next_cursor <= cursor:
                raise NotFoundError("Incomplete AtCoder submission history")
            cursor = next_cursor

        windows = {}
        try:
            contests = await self._http.get_json("https://kenkoooo.com/atcoder/resources/contests.json")
            for contest in contests:
                start = contest["start_epoch_second"]
                windows[contest["id"]] = (start, start + contest["duration_second"])
        except Exception:
            log.debug("AtCoder contest timings unavailable")

        specs: List[_ProblemSpec] = []
        try:
            all_probs = await self._http.get_json(ATCODER_PROBLEMS_URL)
            if isinstance(all_probs, list):
                cutoff = time() - 60 * DAY
                active = {s.get("contest_id") for s in raw_subs if s.get("epoch_second", 0) >= cutoff}
                for p in sorted(all_probs, key=lambda row: str(row.get("problem_index") or row.get("id"))):
                    cid = p.get("contest_id")
                    if cid in active and cid in windows and p.get("id"):
                        rounds.setdefault(cid, (windows[cid][1], []))[1].append(p["id"])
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
            stamp = int(s.get("epoch_second") or 0)
            window = windows.get(p_cid)
            mode = ("live" if window[0] <= stamp < window[1] else "practice") if window else ""
            item = _SubmissionItem(
                problem_id=pid,
                index=pid.rsplit("_", 1)[-1].upper(),
                name=pid,
                rating=None,
                tags=[],
                url=f"https://atcoder.jp/contests/{p_cid}/tasks/{pid}",
                verdict=verdict,
                is_ac=is_ac,
                timestamp_sec=stamp, mode=mode,
                contest_id=p_cid,
            )
            all_subs.append(item)
            if p_cid == contest_id and mode == "live":
                contest_subs.append(item)

        if contest_id not in windows:
            raise NotFoundError("Cannot verify the dates of this AtCoder contest")
        start, end = windows[contest_id]
        return f"AtCoder {contest_id.upper()}", start, (end-start)//60, specs, contest_subs, all_subs

    async def _leetcode_round(self, handle: str, cid: str, rating: int) -> AutopsyResult:
        # Recent submissions mix practice and contests. Only use the attended round.
        history = await self._profiles.contest_history("leetcode", handle, limit=10000)
        matches = [r for r in history if r.contest_id == cid or cid == f"event:{r.event}"
                   or (r.date and cid == f"history:{int(r.date.timestamp())}")]
        if len(matches) != 1:
            raise BadRequestError("No matching LeetCode round for this handle. Check weekly or biweekly.")
        result = matches[0]
        signals = compute_signals([], rating, int(time()), {})
        signals.recent_contests = sum(bool(r.date and r.date.timestamp() >= time() - 60 * DAY) for r in history)
        signals.reason = "LeetCode reports round results without individual submission verdicts."
        metrics = ContestAutopsyMetrics(
            platform_id="leetcode", handle=handle, contest_id=cid, contest_name=result.event,
            contest_result=result, user_rating=rating, signals=signals,
            solved_count=result.solved_count or 0, total_problems=result.total_problems or 0,
        )
        return AutopsyResult(metrics=metrics)
