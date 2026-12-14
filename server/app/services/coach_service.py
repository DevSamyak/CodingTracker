"""Plain async AI Coach service with single-pass grounding sanitization and 5/day fresh quota."""

from __future__ import annotations

import json
import logging
from typing import Any, Dict, List, Literal, Optional, Tuple

from langchain_core.callbacks import AsyncCallbackHandler
from langchain_core.runnables import Runnable
from pydantic import BaseModel, Field
from sqlalchemy import select

from ..core.errors import RateLimitError
from ..db.models import AIReport
from ..db.session import Database
from ..providers.base import utcnow
from ..schemas.models import (
    ContestAutopsyMetrics,
    ContestCoachReport,
    PlatformId,
    ProblemCandidate,
    RecommendedProblem,
)
from .analytics_service import AnalyticsService, AutopsyResult

log = logging.getLogger(__name__)

CoachProvider = Literal["gemini", "groq", "deterministic"]
DAILY_COACH_LIMIT = 5
COACH_LIMIT_MESSAGE = "AI Coach limit reached (5 contest analyses per day). Cached analyses remain unlimited."


class _LLMCoachDraft(BaseModel):
    headline: str
    rank_cost_analysis: str
    immediate_upsolve: Optional[RecommendedProblem] = None
    seven_day_micro_plan: List[str] = Field(default_factory=list)
    recommended_problems: List[RecommendedProblem] = Field(default_factory=list)


class _ProviderSpyCallback(AsyncCallbackHandler):
    """Capture which tagged branch (`gemini` vs `groq`) succeeded inside `with_fallbacks`."""

    def __init__(self) -> None:
        self.provider: Optional[str] = None

    async def on_chain_end(self, outputs: Any, *, tags: Optional[List[str]] = None, **kwargs: Any) -> None:
        for tag in tags or ():
            if tag in ("gemini", "groq"):
                self.provider = tag


def build_coach_llm(
    *,
    gemini_api_key: str = "",
    groq_api_key: str = "",
    gemini_model: str = "gemini-2.5-flash",
    groq_model: str = "llama-3.3-70b-versatile",
    timeout_seconds: float = 20.0,
) -> Optional[Runnable[Any, Any]]:
    """Build structured-output runnable with Gemini primary -> Groq fallback."""
    gemini_key = gemini_api_key.strip()
    groq_key = groq_api_key.strip()
    primary: Optional[Runnable[Any, Any]] = None
    fallback: Optional[Runnable[Any, Any]] = None

    if gemini_key:
        from langchain_google_genai import ChatGoogleGenerativeAI

        primary = (
            ChatGoogleGenerativeAI(
                model=gemini_model,
                google_api_key=gemini_key,
                temperature=0.3,
                timeout=timeout_seconds,
            )
            .with_structured_output(_LLMCoachDraft)
            .with_config(tags=["gemini"])
        )

    if groq_key:
        from langchain_groq import ChatGroq

        fallback = (
            ChatGroq(
                model=groq_model,
                groq_api_key=groq_key,
                temperature=0.3,
                timeout=timeout_seconds,
            )
            .with_structured_output(_LLMCoachDraft)
            .with_config(tags=["groq"])
        )

    if primary is not None and fallback is not None:
        return primary.with_fallbacks([fallback])
    return primary or fallback


def build_anonymized_prompt(autopsy: AutopsyResult) -> str:
    """Build a strict PII-free prompt containing only metrics + verified candidate URLs."""
    m = autopsy.metrics
    accepted = [p for p in m.problem_breakdown if p.solved]
    failed_attempted = [p for p in m.problem_breakdown if not p.solved and p.wrong_submissions > 0]
    missed = [p for p in m.problem_breakdown if not p.solved and p.attempts == 0]
    payload = {
        "contest": {
            "platform": m.platform_id,
            "contest_id": m.contest_id,
            "name": m.contest_name,
            "user_rating": m.user_rating,
            "solved_count": m.solved_count,
            "total_problems": m.total_problems,
            "attempted_count": m.attempted_count,
            "solve_accuracy_pct": m.solve_accuracy_pct,
            "wrong_submissions": m.wrong_submissions,
            "time_to_first_ac_minutes": m.time_to_first_ac_minutes,
            "last_ac_minutes": m.last_ac_minutes,
            "contest_duration_minutes": m.contest_duration_minutes,
            "total_penalty_minutes_lost": m.total_penalty_minutes_lost,
            "performance_trend": m.performance_trend.model_dump(mode="json") if m.performance_trend else None,
            "weakest_tags": m.weakest_tags,
            "next_unsolved_upsolve_target": (
                m.next_unsolved_upsolve_target.model_dump(mode="json")
                if m.next_unsolved_upsolve_target is not None
                else None
            ),
            "accepted_problems": [
                {
                    "index": p.index,
                    "problem_id": p.problem_id,
                    "rating": p.rating,
                    "tags": p.tags,
                    "wrong_submissions": p.wrong_submissions,
                    "time_to_ac_minutes": p.time_to_ac_minutes,
                }
                for p in accepted
            ],
            "failed_attempted_problems": [
                {
                    "index": p.index,
                    "problem_id": p.problem_id,
                    "rating": p.rating,
                    "tags": p.tags,
                    "wrong_submissions": p.wrong_submissions,
                    "penalty_minutes_lost": p.penalty_minutes_lost,
                }
                for p in failed_attempted
            ],
            "missed_problems": [
                {
                    "index": p.index,
                    "problem_id": p.problem_id,
                    "rating": p.rating,
                    "tags": p.tags,
                }
                for p in missed
            ],
        },
        "verified_candidates": [
            {**c.model_dump(mode="json"), "picked_reason": autopsy.candidate_reasons.get(c.url, "")}
            for c in autopsy.candidates
        ],
    }
    return (
        "You are a sharp, supportive ICPC/Grandmaster mentor reviewing a student's contest 1-on-1.\n"
        "Speak in plain, concrete English—answer 'What actually swung this contest, and what should I do next?'\n"
        "FORBIDDEN SLOP & JARGON:\n"
        "- Never use filler phrases like 'great effort', 'consistency is key', 'unlock your potential', "
        "'keep practicing', 'delve into', or vague steps like 'Day 3: Practice DP'.\n"
        "- Never use clinical jargon like 'autopsy', 'matrix', or 'bleed'.\n"
        "- Every sentence must cite at least one real contest fact from DATA (problem index, minute mark, "
        "wrong-attempt count, previous-contest delta, exact topic, or exact rating range).\n"
        "RULES:\n"
        "1. Reference ONLY problem_id and url values that appear verbatim in verified_candidates "
        "or next_unsolved_upsolve_target. Never invent any external URL.\n"
        "2. Do not invent numbers—use only exact counts, times, and ratings present in DATA.\n"
        "3. Provide:\n"
        "   - headline: one crisp, human takeaway line citing the key contest swing.\n"
        "   - rank_cost_analysis: 2 concrete sentences covering solve accuracy / pacing (First AC to Last AC) "
        "and the exact bottleneck or previous-round shift.\n"
        "   - immediate_upsolve: the #1 next problem to solve (from failed/missed contest tasks).\n"
        "   - seven_day_micro_plan: 7 items formatted as 'Day X: <Short Action Title> — <One crisp, specific sentence>':\n"
        "     * Days 1-2: Immediate Upsolve & Penalty Fix targeting exact failed/missed problem(s) and diagnosing the WAs.\n"
        "     * Days 3-5: Time-boxed weak-topic sprints referencing verified_candidates topics & exact rating window with WA <= 1 goal.\n"
        "     * Day 6: Full virtual contest matching contest_duration_minutes (or 90m if null) with a concrete First-AC & WA ceiling target.\n"
        "     * Day 7: 30-min fast review of virtual contest mistakes + re-solving 1 tricky pattern from memory.\n"
        "   - recommended_problems: 3-5 verified problems preserving their concrete selection reason.\n\n"
        f"DATA:\n{json.dumps(payload)}"
    )


def _allowed_candidates(autopsy: AutopsyResult) -> List[ProblemCandidate]:
    allowed = list(autopsy.candidates)
    target = autopsy.metrics.next_unsolved_upsolve_target
    if target is not None and all(c.url != target.url for c in allowed):
        allowed.insert(0, target)
    return allowed


def _format_tag_name(tag: str) -> str:
    special = {
        "dp": "Dynamic Programming",
        "dfs and similar": "DFS & Graph Traversal",
        "dsu": "Disjoint Set Union",
        "fft": "FFT",
        "bitmasks": "Bitmasks",
        "binary search": "Binary Search",
        "two pointers": "Two Pointers",
        "data structures": "Data Structures",
        "number theory": "Number Theory",
    }
    low = tag.strip().lower()
    return special[low] if low in special else (low.replace("_", " ").title() if low else "Problem Solving")


def _top_wrong_problem(m: ContestAutopsyMetrics):
    penalized = [p for p in m.problem_breakdown if p.wrong_submissions > 0]
    return max(penalized, key=lambda p: (p.penalty_minutes_lost, p.wrong_submissions)) if penalized else None


def _deterministic_headline(m: ContestAutopsyMetrics) -> str:
    worst = _top_wrong_problem(m)
    if worst is not None and worst.wrong_submissions >= 2:
        label = worst.index or worst.problem_id
        tries = worst.wrong_submissions
        word = "attempt" if tries == 1 else "attempts"
        return f"{tries} wrong {word} on Problem {label} cost you {worst.penalty_minutes_lost} minutes"
    if m.solved_count == 0:
        next_id = m.next_unsolved_upsolve_target.problem_id if m.next_unsolved_upsolve_target else "A"
        return f"0/{m.total_problems or 1} solved — clean up Problem {next_id} first to reset accuracy"
    if m.total_penalty_minutes_lost == 0:
        return f"Clean round: {m.solved_count}/{m.total_problems} solved with zero wrong attempts"
    return (
        f"Solved {m.solved_count} of {max(m.solved_count, m.total_problems)} — "
        f"cutting {m.total_penalty_minutes_lost}m across {m.wrong_submissions or 1} wrong tries swings rank"
    )


def _deterministic_rank_cost(m: ContestAutopsyMetrics) -> str:
    worst = _top_wrong_problem(m)
    parts: List[str] = []
    if m.attempted_count > 0 and m.solve_accuracy_pct is not None:
        clock = f", first AC at {m.time_to_first_ac_minutes:.1f}m" if m.time_to_first_ac_minutes is not None else ""
        parts.append(f"You converted {m.solved_count} of {m.attempted_count} attempted ({m.solve_accuracy_pct:.0f}%{clock}).")
    elif m.time_to_first_ac_minutes is not None:
        parts.append(f"Your first AC landed at {m.time_to_first_ac_minutes:.1f} minutes.")

    if worst is not None and worst.penalty_minutes_lost > 0:
        label = worst.index or worst.problem_id
        tries = worst.wrong_submissions
        word = "attempt" if tries == 1 else "attempts"
        parts.append(f"{tries} wrong {word} on Problem {label} added {worst.penalty_minutes_lost}m penalty.")
    elif m.total_penalty_minutes_lost > 0:
        parts.append(f"{m.wrong_submissions or 1} wrong submissions added {m.total_penalty_minutes_lost}m of penalty.")
    else:
        parts.append("Zero wrong-attempt penalty protected your tiebreakers.")

    if m.performance_trend is not None and m.performance_trend.summary:
        parts.append(m.performance_trend.summary)
    elif m.weakest_tags:
        parts.append(f"Closing {_format_tag_name(m.weakest_tags[0])} gaps is your clearest lever before the next round.")
    return " ".join(parts)


def _build_deterministic_plan(m: ContestAutopsyMetrics, candidates: Optional[List[ProblemCandidate]] = None) -> List[str]:
    failed = [p for p in m.problem_breakdown if not p.solved and p.wrong_submissions > 0]
    unsolved = [p for p in m.problem_breakdown if not p.solved]
    upsolve_one = failed[0] if failed else (unsolved[0] if unsolved else None)
    upsolve_two = (
        failed[1]
        if len(failed) > 1
        else next((p for p in unsolved if upsolve_one is None or p.problem_id != upsolve_one.problem_id), None)
    )
    p1_label = (
        f"Problem {upsolve_one.index or upsolve_one.problem_id} ({upsolve_one.problem_id})"
        if upsolve_one is not None
        else (f"Problem {m.next_unsolved_upsolve_target.problem_id}" if m.next_unsolved_upsolve_target else "your first missed task")
    )
    wa_note = f" ({upsolve_one.wrong_submissions} WAs in contest)" if upsolve_one and upsolve_one.wrong_submissions > 0 else ""
    p2_label = f"Problem {upsolve_two.index or upsolve_two.problem_id} ({upsolve_two.problem_id})" if upsolve_two else p1_label

    gap_tags = [t for p in failed + unsolved for t in p.tags] or list(m.weakest_tags)
    gap_tags = list(dict.fromkeys(gap_tags))
    weak1 = _format_tag_name(gap_tags[0]) if gap_tags else "Implementation"
    weak2 = _format_tag_name(gap_tags[1]) if len(gap_tags) > 1 else weak1

    base = m.user_rating if m.user_rating > 0 else 1200
    lo, hi = max(800, base - 100), base + 200
    target_pid = m.next_unsolved_upsolve_target.problem_id if m.next_unsolved_upsolve_target else None
    cand_refs = [c.problem_id for c in (candidates or []) if c.problem_id != target_pid]
    sprint_a = cand_refs[0] if cand_refs else f"{lo}–{hi} {weak1} set"
    sprint_b = cand_refs[1] if len(cand_refs) > 1 else f"{lo}–{hi} {weak2} set"
    sim_minutes = m.contest_duration_minutes or 90
    first_ac_goal = 12 if (m.time_to_first_ac_minutes is not None and m.time_to_first_ac_minutes > 15) else 10
    solved_goal = min(max(2, m.solved_count + 1), max(2, m.total_problems or 4))

    return [
        f"Day 1: Upsolve {p1_label} — Diagnose the bug behind{wa_note or ' the block'} and code an AC from scratch without the editorial.",
        f"Day 2: Clean Re-Implement {p2_label} — Solve {p2_label} in a 40-min block and write 3 adversarial boundary tests before submitting.",
        f"Day 3: 45-Min {weak1} Sprint — Solve {sprint_a} in {lo}–{hi} with a hard rule of at most 1 wrong submission.",
        f"Day 4: Timed {weak2} Block — Run 50-min focused reps on {sprint_b} ({lo}–{hi}), dry-running overflow and bounds before submit.",
        f"Day 5: Penalty-Free Pairs — Solve two {lo}–{hi} {weak1} tasks in 50 minutes aiming for zero WA on both.",
        f"Day 6: {sim_minutes}-Min Virtual Contest — Full simulation of a rated round: target First AC under {first_ac_goal}m and {solved_goal}+ solves with <= 1 WA.",
        f"Day 7: 30-Min Mistake Audit — Re-solve one virtual-contest miss from memory and log the exact template fix for {weak1}.",
    ]


def build_deterministic_draft(autopsy: AutopsyResult) -> _LLMCoachDraft:
    m = autopsy.metrics
    immediate = None
    if m.next_unsolved_upsolve_target is not None:
        t = m.next_unsolved_upsolve_target
        immediate = RecommendedProblem(
            problem_id=t.problem_id,
            name=t.name,
            rating=t.rating,
            tags=list(t.tags),
            url=t.url,
            reason=autopsy.candidate_reasons.get(t.url) or "Finish the one that got away — first unsolved problem in contest order.",
        )
    recs = [
        RecommendedProblem(
            problem_id=c.problem_id,
            name=c.name,
            rating=c.rating,
            tags=list(c.tags),
            url=c.url,
            reason=(
                autopsy.candidate_reasons.get(c.url)
                or f"Verified problem in [{max(800, (m.user_rating or 1200) - 100)}, {(m.user_rating or 1200) + 200}] targeting {', '.join(c.tags[:2]) or 'contest recovery'}."
            ),
        )
        for c in autopsy.candidates[:5]
    ]
    return _LLMCoachDraft(
        headline=_deterministic_headline(m),
        rank_cost_analysis=_deterministic_rank_cost(m),
        immediate_upsolve=immediate,
        seven_day_micro_plan=_build_deterministic_plan(m, autopsy.candidates),
        recommended_problems=recs,
    )


def sanitize_llm_draft(draft: _LLMCoachDraft, autopsy: AutopsyResult) -> _LLMCoachDraft:
    """Drop unverified URLs/problem_ids in one pass and fill from verified candidates."""
    m = autopsy.metrics
    by_url = {c.url: c for c in _allowed_candidates(autopsy)}

    def _verify(item: Optional[RecommendedProblem]) -> Optional[RecommendedProblem]:
        if item is None:
            return None
        cand = by_url.get(item.url.strip())
        if cand is None or (item.problem_id and item.problem_id != cand.problem_id):
            return None
        return RecommendedProblem(
            problem_id=cand.problem_id,
            name=cand.name,
            rating=cand.rating,
            tags=list(cand.tags),
            url=cand.url,
            reason=(
                item.reason.strip()
                or autopsy.candidate_reasons.get(cand.url)
                or f"Targets {', '.join(cand.tags[:2]) or 'upsolve accuracy'}"
            ),
        )

    immediate = _verify(draft.immediate_upsolve)
    if immediate is None and m.next_unsolved_upsolve_target is not None:
        t = m.next_unsolved_upsolve_target
        immediate = RecommendedProblem(
            problem_id=t.problem_id,
            name=t.name,
            rating=t.rating,
            tags=list(t.tags),
            url=t.url,
            reason=autopsy.candidate_reasons.get(t.url) or "Finish the one that got away — first unsolved contest problem.",
        )

    recs: List[RecommendedProblem] = []
    seen: set[str] = set()
    for raw in draft.recommended_problems:
        clean = _verify(raw)
        if clean is not None and clean.url not in seen:
            recs.append(clean)
            seen.add(clean.url)

    target_count = min(5, max(3, len(autopsy.candidates)))
    for cand in autopsy.candidates:
        if len(recs) >= target_count:
            break
        if cand.url not in seen:
            recs.append(
                RecommendedProblem(
                    problem_id=cand.problem_id,
                    name=cand.name,
                    rating=cand.rating,
                    tags=list(cand.tags),
                    url=cand.url,
                    reason=(
                        autopsy.candidate_reasons.get(cand.url)
                        or f"Verified {cand.rating or ''} practice targeting {', '.join(cand.tags[:2]) or 'contest gaps'}.".strip()
                    ),
                )
            )
            seen.add(cand.url)

    plan = [step.strip() for step in draft.seven_day_micro_plan if step.strip()][:7]
    return _LLMCoachDraft(
        headline=draft.headline.strip() or _deterministic_headline(m),
        rank_cost_analysis=draft.rank_cost_analysis.strip() or _deterministic_rank_cost(m),
        immediate_upsolve=immediate,
        seven_day_micro_plan=plan or _build_deterministic_plan(m, autopsy.candidates),
        recommended_problems=recs[:5],
    )


def _coerce_draft(raw: Any) -> _LLMCoachDraft:
    if isinstance(raw, _LLMCoachDraft):
        return raw
    if isinstance(raw, ContestCoachReport):
        return _LLMCoachDraft(
            headline=raw.headline,
            rank_cost_analysis=raw.rank_cost_analysis,
            immediate_upsolve=raw.immediate_upsolve,
            seven_day_micro_plan=list(raw.seven_day_micro_plan),
            recommended_problems=list(raw.recommended_problems),
        )
    return _LLMCoachDraft.model_validate(raw)


async def _load_cached_report(
    db: Database,
    platform_id: str,
    handle: str,
    contest_id: str,
) -> Optional[ContestCoachReport]:
    key = (platform_id, handle.strip().lower(), contest_id.strip())
    async with db.session() as sess:
        row = (
            await sess.execute(
                select(AIReport).where(
                    AIReport.platform_id == key[0],
                    AIReport.handle == key[1],
                    AIReport.contest_id == key[2],
                )
            )
        ).scalar_one_or_none()
    if row is None:
        return None
    try:
        return ContestCoachReport.model_validate(json.loads(row.report_json)).model_copy(update={"cached": True})
    except Exception:
        return None


async def _save_report(
    db: Database,
    report: ContestCoachReport,
) -> None:
    key = (report.platform_id, report.handle.strip().lower(), report.contest_id.strip())
    payload = report.model_copy(update={"cached": False}).model_dump_json(by_alias=True)
    now = utcnow()
    async with db.session() as sess:
        row = (
            await sess.execute(
                select(AIReport).where(
                    AIReport.platform_id == key[0],
                    AIReport.handle == key[1],
                    AIReport.contest_id == key[2],
                )
            )
        ).scalar_one_or_none()
        if row is None:
            sess.add(
                AIReport(
                    platform_id=key[0],
                    handle=key[1],
                    contest_id=key[2],
                    report_json=payload,
                    provider=report.provider,
                    created_at=now,
                )
            )
        else:
            row.report_json = payload
            row.provider = report.provider
            row.created_at = now
        await sess.commit()


async def _generate_draft(llm: Optional[Runnable[Any, Any]], autopsy: AutopsyResult) -> Tuple[_LLMCoachDraft, CoachProvider]:
    if llm is None:
        return build_deterministic_draft(autopsy), "deterministic"
    prompt = build_anonymized_prompt(autopsy)
    spy = _ProviderSpyCallback()
    try:
        raw = await llm.ainvoke(prompt, config={"callbacks": [spy]})
        provider: CoachProvider = spy.provider if spy.provider in ("gemini", "groq") else "gemini"  # type: ignore[assignment]
        return _coerce_draft(raw), provider
    except Exception as exc:
        log.warning("Coach LLM failed after fallbacks; using deterministic coach: %r", exc)
        return build_deterministic_draft(autopsy), "deterministic"


class CoachService:
    def __init__(
        self,
        *,
        analytics: AnalyticsService,
        db: Database,
        llm: Optional[Runnable[Any, Any]] = None,
    ):
        self._analytics = analytics
        self._db = db
        self._llm = llm
        self._daily_counts: Dict[str, int] = {}

    def _check_and_increment_quota(self, rate_limit_key: Optional[str], platform_id: str, handle: str) -> None:
        if not rate_limit_key:
            return
        day = utcnow().strftime("%Y-%m-%d")
        quota_key = f"{day}:{rate_limit_key}:{platform_id}:{handle.lower()}"
        used = self._daily_counts.get(quota_key, 0)
        if used >= DAILY_COACH_LIMIT:
            raise RateLimitError(COACH_LIMIT_MESSAGE)
        self._daily_counts[quota_key] = used + 1

    async def contest_review(
        self,
        *,
        platform_id: PlatformId,
        handle: str,
        contest_id: str,
        rate_limit_key: Optional[str] = None,
        force_regenerate: bool = False,
    ) -> ContestCoachReport:
        clean_handle = handle.strip()
        clean_cid = contest_id.strip()

        if not force_regenerate:
            cached = await _load_cached_report(self._db, platform_id, clean_handle, clean_cid)
            if cached is not None and getattr(cached, "analysis_version", 1) >= 2:
                return cached

        self._check_and_increment_quota(rate_limit_key, platform_id, clean_handle)

        autopsy = await self._analytics.build_autopsy(platform_id, clean_handle, clean_cid)
        draft, provider = await _generate_draft(self._llm, autopsy)
        clean_draft = sanitize_llm_draft(draft, autopsy)

        report = ContestCoachReport(
            platform_id=platform_id,
            handle=clean_handle,
            contest_id=clean_cid,
            analysis_version=2,
            headline=clean_draft.headline,
            rank_cost_analysis=clean_draft.rank_cost_analysis,
            immediate_upsolve=clean_draft.immediate_upsolve,
            seven_day_micro_plan=clean_draft.seven_day_micro_plan,
            recommended_problems=clean_draft.recommended_problems,
            metrics=autopsy.metrics,
            provider=provider,
            cached=False,
            created_at=utcnow(),
        )
        await _save_report(self._db, report)
        return report
