"""Deterministic contest autopsy & verified upsolve candidate selector (0 LLM calls)."""

from __future__ import annotations

import json
import logging
import re
from time import monotonic
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Set, Tuple

from sqlalchemy import select

from ..core.errors import BadRequestError, NotFoundError
from ..db.models import ProblemCatalog
from ..db.session import Database
from ..providers.base import HttpClient, validate_handle
from ..providers.codeforces import BASE as CF_BASE
from .catalog_service import CF_PROBLEMSET_URL, parse_codeforces_catalog
from ..schemas.models import (
    ContestAutopsyMetrics,
    ContestResult,
    PerformanceTrend,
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
    contest_id: Optional[str] = None


@dataclass
class AutopsyResult:
    metrics: ContestAutopsyMetrics
    candidates: List[ProblemCandidate] = field(default_factory=list)
    candidate_reasons: Dict[str, str] = field(default_factory=dict)
    eligible: List[ProblemCandidate] = field(default_factory=list)
    submissions: List[_SubmissionItem] = field(default_factory=list)


def _format_topic_label(tag: str) -> str:
    special = {
        "dp": "Dynamic Programming",
        "dfs and similar": "DFS & Graphs",
        "dsu": "Disjoint Set Union",
        "fft": "FFT",
        "bitmasks": "Bitmasks",
        "binary search": "Binary Search",
        "two pointers": "Two Pointers",
        "data structures": "Data Structures",
        "number theory": "Number Theory",
    }
    low = tag.strip().lower()
    if low in special:
        return special[low]
    return low.replace("_", " ").title() if low else "Problem Solving"


def _judged(sub: _SubmissionItem) -> bool:
    return sub.is_ac or sub.verdict.upper() not in {
        "COMPILATION_ERROR", "CE", "TESTING", "WJ", "WR", "UNKNOWN", "SKIPPED",
        "JUDGEMENT_FAILED", "IE", "QUEUED",
    }


def _accuracy(solved: int, wrong: int) -> Optional[float]:
    return round(100 * solved / (solved + wrong), 1) if solved + wrong else None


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
            if _judged(s):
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
            if s.contest_id is not None and s.contest_id.strip().lower() == prev_cid.lower()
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
    if start_sec is None and contest_submissions:
        start_sec = min(s.timestamp_sec for s in contest_submissions)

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
        if any(_judged(s) for s in subs):
            attempted_count += 1
        solved = False
        wrong_count = 0
        ac_sec: Optional[int] = None
        verdicts: List[str] = []

        for s in subs:
            if not _judged(s):
                continue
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
            else:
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
                attempts=len(verdicts),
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
    solve_accuracy_pct = _accuracy(solved_count, total_wrong_submissions)

    # Topic accuracy matrix over user's submission history (or contest submissions)
    matrix_source = all_submissions if all_submissions else contest_submissions
    prob_stats: Dict[str, Tuple[bool, int, List[str], Optional[int]]] = {}
    for sub in sorted(matrix_source, key=lambda s: s.timestamp_sec):
        solved_prev, wrong_prev, tags, rating = prob_stats.get(
            sub.problem_id, (False, 0, list(sub.tags), sub.rating)
        )
        if solved_prev or not _judged(sub):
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
            accuracy_pct=_accuracy(vals[1], vals[2]) or 0.0,
        )
        for (tag, band), vals in sorted(
            band_agg.items(),
            key=lambda kv: (kv[1][1] / max(1, kv[1][1] + kv[1][2]), -kv[1][2], kv[0][0]),
        )
    ]

    weakest_tags = [
        tag
        for tag, vals in sorted(
            tag_totals.items(),
            key=lambda kv: (kv[1][1] / max(1, kv[1][1] + kv[1][2]), -kv[1][2], kv[0]),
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
        topic_accuracy_matrix=matrix[:20],
        problem_breakdown=breakdown,
    )


def _build_candidate_reason(
    cand: ProblemCandidate,
    *,
    is_contest_gap: bool,
    metrics: ContestAutopsyMetrics,
    failed_or_unsolved: List[ProblemAttemptBreakdown],
) -> str:
    topic = _format_topic_label(cand.tags[0]) if cand.tags else "Contest Pattern"
    if is_contest_gap:
        matched = next((p for p in failed_or_unsolved if p.problem_id == cand.problem_id), None)
        parts: List[str] = []
        if matched is not None and matched.wrong_submissions > 0:
            noun = "failed attempt" if matched.wrong_submissions == 1 else "failed attempts"
            parts.append(f"Finish the one that got away ({matched.wrong_submissions} {noun})")
        else:
            parts.append("Missed in contest")
        parts.append(topic)
        if cand.rating:
            parts.append(str(cand.rating))
        return " • ".join(parts)

    cand_tags = {t.lower() for t in cand.tags}
    gap_prob = next(
        (
            p
            for p in failed_or_unsolved
            if any(t.lower() in cand_tags for t in p.tags)
        ),
        None,
    )
    lead = (
        f"Targets Problem {gap_prob.index or gap_prob.problem_id} gap"
        if gap_prob is not None
        else "Weak-topic sprint"
    )
    if gap_prob:
        topic = _format_topic_label(next(t for t in gap_prob.tags if t.lower() in cand_tags))
    parts = [lead, topic] if gap_prob else ["Rating practice" if not cand.tags else "Topic practice", topic]
    if cand.rating and metrics.user_rating > 0:
        diff = cand.rating - metrics.user_rating
        if diff > 0:
            parts.append(f"+{diff} above your rating")
        elif diff < 0:
            parts.append(f"{diff} vs your rating")
        else:
            parts.append(f"{cand.rating} (at your rating)")
    elif cand.rating:
        parts.append(str(cand.rating))
    return " • ".join(parts)


def select_practice(pool: List[ProblemCandidate], metrics: ContestAutopsyMetrics,
                    missed_tags: List[str], excluded: Set[str]) -> List[ProblemCandidate]:
    return eligible_practice(pool, metrics, missed_tags, excluded, limit=6)


def eligible_practice(pool, metrics, missed_tags, excluded, limit=20):
    """Keep both rating bands represented before the planner chooses its subset."""
    base = metrics.user_rating
    lo, hi = (base - 100, base + 200) if base else (800, 1100)
    pattern = (r"https://codeforces[.]com/problemset/problem/[0-9]+/[A-Za-z0-9]+"
               if metrics.platform_id == "codeforces"
               else r"https://atcoder[.]jp/contests/[a-zA-Z0-9_-]+/tasks/[a-zA-Z0-9_-]+")
    topics = [t.lower() for t in (missed_tags or metrics.weakest_tags[:3]) if not t.startswith("*")]
    groups = [[], []]
    for c in pool:
        if c.platform_id != metrics.platform_id or c.problem_id in excluded or c.rating is None or not lo <= c.rating <= hi:
            continue
        if not re.fullmatch(pattern, c.url):
            continue
        tags = {t.lower() for t in c.tags}
        matches = [i for i, tag in enumerate(topics) if tag in tags]
        if (topics and not matches) or "*special" in tags or (missed_tags and not topics):
            continue
        stretch = bool(base and missed_tags and matches and c.rating >= base + 100)
        groups[stretch].append((min(matches, default=0), -len(matches), abs(c.rating - (base or 900)), c.problem_id, c))

    selected = []
    seen = set()
    ids = set()
    for index, group in enumerate(groups):
        cap = limit - len(selected) if index else max(limit // 2, limit - len(groups[1]))
        if limit == 6:
            cap = 3
        # Cover different missed topics and rating steps before repeating a pairing.
        start = len(selected)
        used = set()
        ranked = sorted(group, key=lambda row: row[:4])
        for repeat in (False, True):
            for topic, _, _, _, c in ranked:
                key = (topic, c.rating)
                if len(selected) - start >= cap:
                    break
                if c.problem_id in ids or c.name.casefold() in seen or (key in used and not repeat):
                    continue
                selected.append(c)
                ids.add(c.problem_id)
                seen.add(c.name.casefold())
                used.add(key)
                if len(selected) >= limit:
                    return selected
    return selected


class AnalyticsService:
    def __init__(
        self,
        *,
        http: HttpClient,
        profiles: ProfileService,
        db: Database,
    ):
        self._http = http
        self._profiles = profiles
        self._db = db
        self._cf_pool: List[ProblemCandidate] = []
        self._catalog_refresh_at = 0.0

    async def _catalog(self, platform: PlatformId, rating: int) -> List[ProblemCandidate]:
        lo, hi = (rating - 100, rating + 200) if rating else (800, 1100)
        async with self._db.session() as sess:
            rows = (await sess.execute(select(ProblemCatalog).where(
                ProblemCatalog.platform_id == platform, ProblemCatalog.rating.between(lo, hi)
            ))).scalars().all()
        if not rows and platform == "codeforces":
            # Newly deployed servers may not have run the scheduled catalog sync yet.
            if monotonic() >= self._catalog_refresh_at:
                self._catalog_refresh_at = monotonic() + 60
                try:
                    payload = await self._http.get_json(CF_PROBLEMSET_URL)
                    items = parse_codeforces_catalog(payload)
                    if items:
                        self._cf_pool = items
                        self._catalog_refresh_at = monotonic() + 21600
                except Exception as exc:
                    log.debug("Practice catalog unavailable: %r", exc)
            return self._cf_pool
        pool = []
        for row in rows:
            try:
                tags = json.loads(row.tags_json or "[]")
            except ValueError:
                continue
            if isinstance(tags, list) and all(isinstance(t, str) for t in tags):
                pool.append(ProblemCandidate(platform_id=platform, problem_id=row.problem_id,
                    name=row.name, rating=row.rating, tags=tags, url=row.url))
        return pool


    async def leetcode_result(self, handle: str, contest_id: str) -> ContestResult:
        history = await self._profiles.contest_history("leetcode", validate_handle(handle), limit=1000)
        key = contest_id.lower().replace(" ", "-")
        if key.isdigit():
            key = "weekly-contest-" + key
        for result in history:
            if key in (result.contest_id, result.event.lower().replace(" ", "-")):
                return result
        raise NotFoundError("No matching LeetCode contest in this handle’s history.")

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
        if platform_id == "codeforces":
            contest_name, start_sec, duration_min, specs, contest_subs, all_subs = (
                await self._fetch_codeforces(clean_handle, clean_cid, solved_ids)
            )
        elif platform_id == "atcoder":
            contest_name, start_sec, duration_min, specs, contest_subs, all_subs = (
                await self._fetch_atcoder(clean_handle, clean_cid, solved_ids)
            )
        else:
            raise BadRequestError(f"Contest analysis is not supported for platform '{platform_id}'")

        if not specs and not contest_subs:
            raise NotFoundError("No contest problems or submissions found for this round.")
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

        # Section 3: anchor catalog selection strictly to failed/unsolved contest topics & [rating-100, rating+200]
        failed_or_unsolved = sorted(
            [p for p in metrics.problem_breakdown if not p.solved],
            key=lambda p: (0 if p.wrong_submissions > 0 else 1, p.index),
        )
        contest_weak_tags: List[str] = []
        for p in failed_or_unsolved:
            for tag in p.tags:
                if tag not in contest_weak_tags:
                    contest_weak_tags.append(tag)
        # A later practice AC closes the upsolve without changing the contest result.
        remaining = [p for p in failed_or_unsolved if p.problem_id not in solved_ids]
        next_up = remaining[0] if remaining else None
        metrics.next_unsolved_upsolve_target = ProblemCandidate(
            platform_id=platform_id, problem_id=next_up.problem_id, name=next_up.name,
            rating=next_up.rating, tags=next_up.tags, url=next_up.url,
        ) if next_up else None
        excluded = solved_ids | {p.problem_id for p in metrics.problem_breakdown}
        pool = await self._catalog(platform_id, user_rating)
        chosen = select_practice(pool, metrics, contest_weak_tags, excluded)
        eligible = eligible_practice(pool, metrics, contest_weak_tags, excluded)
        if metrics.next_unsolved_upsolve_target:
            chosen.insert(0, metrics.next_unsolved_upsolve_target)

        reasons: Dict[str, str] = {}
        next_up_url = metrics.next_unsolved_upsolve_target.url if metrics.next_unsolved_upsolve_target else None
        for c in chosen:
            reasons[c.url] = _build_candidate_reason(
                c,
                is_contest_gap=(next_up_url is not None and c.url == next_up_url),
                metrics=metrics,
                failed_or_unsolved=failed_or_unsolved,
            )

        return AutopsyResult(metrics=metrics, candidates=chosen, candidate_reasons=reasons,
                             eligible=eligible, submissions=all_subs)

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
            params={"handle": handle, "from": 1, "count": 10000},
        )
        if status_res.get("status") != "OK":
            raise NotFoundError(f"Could not fetch Codeforces submissions for '{handle}'")
        raw_subs: List[Dict[str, Any]] = status_res.get("result") or []
        while raw_subs and len(raw_subs) % 10000 == 0:
            page = await self._http.get_json(
                f"{CF_BASE}/user.status", params={"handle": handle, "from": len(raw_subs) + 1, "count": 10000}
            )
            extra = page.get("result") or []
            if not extra or extra[-1].get("id") == raw_subs[-1].get("id"):
                break
            raw_subs.extend(extra)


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
        virtual_subs: List[_SubmissionItem] = []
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
            )
            all_subs.append(item)
            if str(p_cid) == str(cid_num):
                contest_all_subs.append(item)
                if participant_type in live_types:
                    contest_live_subs.append(item)
                elif participant_type == "VIRTUAL":
                    virtual_subs.append(item)

        contest_subs = contest_live_subs or virtual_subs or contest_all_subs
        if start_sec and duration_min and not (virtual_subs and not contest_live_subs):
            end = start_sec + duration_min * 60
            contest_subs = [s for s in contest_subs if start_sec <= s.timestamp_sec < end]
        if virtual_subs and not contest_live_subs:
            start_sec = None
        return contest_name, start_sec, duration_min, specs, contest_subs, all_subs

    async def _fetch_atcoder(
        self, handle: str, contest_id: str, solved_ids: Set[str]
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
            if not isinstance(page, list) or not page:
                break
            latest = max(int(row.get("epoch_second") or 0) for row in page)
            if latest < cursor:
                break
            raw_subs.extend(page)
            if len(page) < 500:
                break
            cursor = latest + 1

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

        start = duration = None
        try:
            events = await self._http.get_json("https://kenkoooo.com/atcoder/resources/contests.json")
            event = next((e for e in events if e.get("id") == contest_id), None)
            if event:
                start, duration = int(event["start_epoch_second"]), int(event["duration_second"])
        except Exception as exc:
            log.debug("AtCoder contest window unavailable: %r", exc)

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
                contest_id=p_cid,
            )
            all_subs.append(item)
            if p_cid == contest_id and (not start or not duration or start <= item.timestamp_sec < start + duration):
                contest_subs.append(item)

        return f"AtCoder {contest_id.upper()}", start, duration // 60 if duration else None, specs, contest_subs, all_subs
