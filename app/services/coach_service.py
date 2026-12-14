"""Plain async AI Coach service with single-pass grounding sanitization and 5/day fresh quota."""

from __future__ import annotations

import json
import logging
from typing import Any, Dict, List, Literal, Optional, Tuple

from langchain_core.callbacks import AsyncCallbackHandler
from langchain_core.runnables import Runnable
from pydantic import BaseModel, Field
from sqlalchemy import select, text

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
        "   - Accuracy counts the first AC per problem divided by those ACs plus all judged failures before AC. "
        "Never use solved problems divided by attempted problems. Do not infer rank loss or penalty minutes. "
        "Leave the practice fields empty. The server builds them from the verified catalog.\n"
        f"DATA:\n{json.dumps(payload)}"
    )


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
        return f"{tries} wrong {word} on Problem {label} — reproduce the first failing case"
    if m.solved_count == 0:
        next_id = m.next_unsolved_upsolve_target.problem_id if m.next_unsolved_upsolve_target else "A"
        return f"Start with {next_id} from this round" if m.next_unsolved_upsolve_target else "Review your contest solutions"
    if m.total_penalty_minutes_lost == 0:
        return f"Clean round: {m.solved_count}/{m.total_problems} solved with zero wrong attempts"
    return (
        f"Solved {m.solved_count} of {max(m.solved_count, m.total_problems)} — "
        f"review the {m.wrong_submissions} failed submissions"
    )


def _deterministic_rank_cost(m: ContestAutopsyMetrics) -> str:
    worst = _top_wrong_problem(m)
    parts: List[str] = []
    if m.attempted_count > 0 and m.solve_accuracy_pct is not None:
        clock = f", first AC at {m.time_to_first_ac_minutes:.1f}m" if m.time_to_first_ac_minutes is not None else ""
        parts.append(f"You solved {m.solved_count} problems in {m.solved_count + m.wrong_submissions} judged attempts ({m.solve_accuracy_pct:g}% accuracy{clock}).")
    elif m.time_to_first_ac_minutes is not None:
        parts.append(f"Your first AC landed at {m.time_to_first_ac_minutes:.1f} minutes.")

    if worst is not None and worst.penalty_minutes_lost > 0:
        label = worst.index or worst.problem_id
        tries = worst.wrong_submissions
        word = "attempt" if tries == 1 else "attempts"
        parts.append(f"Problem {label} took {tries} failed {word}. Reproduce the first failure before rewriting.")
    elif m.solved_count:
        parts.append("Every accepted solution passed on its first judged try.")

    if m.performance_trend is not None and m.performance_trend.summary:
        parts.append(m.performance_trend.summary)
    elif m.weakest_tags:
        parts.append(f"Closing {_format_tag_name(m.weakest_tags[0])} gaps is your clearest lever before the next round.")
    return " ".join(parts)


def _build_deterministic_plan(m: ContestAutopsyMetrics, drills: List[RecommendedProblem]) -> List[str]:
    target = m.next_unsolved_upsolve_target or _top_wrong_problem(m)
    if target is None and m.problem_breakdown:
        target = m.problem_breakdown[-1]
    if target is None:
        return []
    task = f"{target.problem_id} ({target.name})"
    focus = next((p for p in m.problem_breakdown if p.problem_id == target.problem_id), None)
    failure = next((v for v in (focus.verdicts if focus else []) if v not in ("AC", "OK")), "")
    diagnose = {
        "TIME_LIMIT_EXCEEDED": "Estimate the operation count at maximum input and remove the slowest loop.",
        "TLE": "Compare the worst-case operation count with the time limit.",
        "WRONG_ANSWER": "Find the smallest counterexample by comparing with a brute-force solution.",
        "WA": "Find the smallest counterexample by comparing with a brute-force solution.",
        "RUNTIME_ERROR": "Trace array bounds and empty inputs with a debugger.",
    }.get(failure, "Write the key invariant and test it on three boundary cases.")
    action = "Upsolve" if m.next_unsolved_upsolve_target else "Rebuild"
    steps = [
        f"{action} {task} in 40 minutes. If stuck, read one hint, then close it and finish independently.",
        f"Test {target.problem_id} for 25 minutes. {diagnose}",
    ]
    fallback = [
        f"Run a 30-minute sprint on {target.problem_id} from a blank file. Compare with yesterday’s solution.",
        f"Spend 25 minutes proving why {target.problem_id} works. Identify one input that breaks a simpler approach.",
        f"Retest {target.problem_id} in 20 minutes. Check minimum, maximum and repeated inputs before submitting.",
    ]
    for i, minutes in enumerate((30, 40, 50)):
        if i >= len(drills):
            steps.append(fallback[i])
            continue
        drill = drills[i]
        steps.append(f"{minutes}-minute sprint on {drill.problem_id} ({drill.name}). "
                     "Write the expected complexity first and aim for a first-try acceptance.")
    goal = min(m.total_problems, m.solved_count + 1)
    steps.extend([
        f"Run a {m.contest_duration_minutes or 90}-minute virtual contest. Aim for {goal} "
        f"{'solve' if goal == 1 else 'solves'} with at most one failed submission.",
        "Spend 30 minutes re-solving the hardest task from the simulation. Save one regression test and one decision to repeat.",
    ])
    return [f"Day {day}: {step}" for day, step in enumerate(steps, 1)]


def build_deterministic_draft(autopsy: AutopsyResult) -> _LLMCoachDraft:
    m = autopsy.metrics

    def practice(c: ProblemCandidate) -> RecommendedProblem:
        return RecommendedProblem(problem_id=c.problem_id, name=c.name, rating=c.rating,
                                  tags=c.tags, url=c.url, reason=autopsy.candidate_reasons.get(c.url, ""))

    target = m.next_unsolved_upsolve_target
    drills = [practice(c) for c in autopsy.candidates if not target or c.problem_id != target.problem_id]
    drills.sort(key=lambda c: c.rating or 0)
    return _LLMCoachDraft(
        headline=_deterministic_headline(m),
        rank_cost_analysis=_deterministic_rank_cost(m),
        immediate_upsolve=practice(target) if target else None,
        seven_day_micro_plan=_build_deterministic_plan(m, drills),
        recommended_problems=drills,
    )


def sanitize_llm_draft(draft: _LLMCoachDraft, autopsy: AutopsyResult) -> _LLMCoachDraft:
    """Use AI for narrative only. Practice links, ordering and all seven days are server-owned."""
    clean = build_deterministic_draft(autopsy)
    if draft.headline.strip():
        clean.headline = draft.headline.strip()
    if draft.rank_cost_analysis.strip():
        clean.rank_cost_analysis = draft.rank_cost_analysis.strip()
    return clean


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
    except Exception:
        log.warning("AI service unavailable. Returning calculated feedback.")
        return build_deterministic_draft(autopsy), "deterministic"


class CoachService:
    def __init__(
        self,
        *,
        analytics: AnalyticsService,
        db: Database,
        llm: Optional[Runnable[Any, Any]] = None,
        daily_ai_limit: int = 100,
    ):
        self._analytics = analytics
        self._db = db
        self._llm = llm
        self._daily_ai_limit = daily_ai_limit

    async def _reserve_review(self, account_id: str) -> None:
        # SQLite and PostgreSQL both check and increment in one statement.
        # If either limit is reached the whole transaction rolls back.
        day = utcnow().date().isoformat()
        reserve = text("""
            INSERT INTO coach_usage (scope, day, uses) VALUES (:scope, :day, 1)
            ON CONFLICT (scope) DO UPDATE SET
                day = :day,
                uses = CASE WHEN coach_usage.day = :day THEN coach_usage.uses + 1 ELSE 1 END
            WHERE coach_usage.day <> :day OR coach_usage.uses < :limit
            RETURNING uses
        """)
        async with self._db.session() as session:
            for scope, limit, message in (
                ("user:" + account_id, DAILY_COACH_LIMIT, COACH_LIMIT_MESSAGE),
                ("global", self._daily_ai_limit, "Daily AI capacity reached. Try again tomorrow."),
            ):
                if not limit:
                    raise RateLimitError(message)
                result = await session.execute(reserve, {"scope": scope, "day": day, "limit": limit})
                if result.scalar_one_or_none() is None:
                    raise RateLimitError(message)
            await session.commit()

    async def contest_review(
        self,
        *,
        platform_id: PlatformId,
        handle: str,
        contest_id: str,
        account_id: Optional[str] = None,
        force_regenerate: bool = False,
    ) -> ContestCoachReport:
        clean_handle = handle.strip()
        clean_cid = contest_id.strip()

        if platform_id == "leetcode":
            result = await self._analytics.leetcode_result(clean_handle, clean_cid)
            return ContestCoachReport(
                platform_id=platform_id, handle=clean_handle, contest_id=clean_cid, analysis_version=3,
                headline=result.event, contest_result=result,
                rank_cost_analysis="Deeper AI analysis is unavailable for LeetCode. Only contest history is verified.",
                metrics=ContestAutopsyMetrics(platform_id=platform_id, handle=clean_handle,
                                              contest_id=clean_cid, contest_name=result.event),
            )

        if account_id and not force_regenerate:
            cached = await _load_cached_report(self._db, platform_id, clean_handle, clean_cid)
            if cached is not None and getattr(cached, "analysis_version", 1) >= 3:
                return cached

        autopsy = await self._analytics.build_autopsy(platform_id, clean_handle, clean_cid)
        # Flutter has no account login. Its public report never uses paid AI or the AI cache.
        llm = self._llm if account_id else None
        if llm is not None and account_id:
            await self._reserve_review(account_id)
        draft, provider = await _generate_draft(llm, autopsy)
        clean_draft = sanitize_llm_draft(draft, autopsy)

        m = autopsy.metrics
        missed = {tag.lower() for p in m.problem_breakdown if not p.solved for tag in p.tags if not tag.startswith("*")}
        stretch = [c for c in clean_draft.recommended_problems
                   if m.user_rating and c.rating and 100 <= c.rating - m.user_rating <= 200
                   and any(tag.lower() in missed for tag in c.tags)]
        report = ContestCoachReport(
            platform_id=platform_id,
            handle=clean_handle,
            contest_id=clean_cid,
            analysis_version=3,
            headline=clean_draft.headline,
            rank_cost_analysis=clean_draft.rank_cost_analysis,
            immediate_upsolve=clean_draft.immediate_upsolve,
            seven_day_micro_plan=clean_draft.seven_day_micro_plan,
            recommended_problems=[c for c in clean_draft.recommended_problems if c not in stretch],
            stretch_problems=stretch,
            metrics=autopsy.metrics,
            provider=provider,
            cached=False,
            created_at=utcnow(),
        )
        if account_id:
            await _save_report(self._db, report)
        return report
