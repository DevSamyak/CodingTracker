"""Contest reviews, validated practice plans and per-account progress."""

from __future__ import annotations

import asyncio
import json
import logging
from sqlalchemy.orm.exc import StaleDataError
from sqlalchemy.exc import IntegrityError
from typing import Any, List, Literal, Optional

from langchain_core.callbacks import AsyncCallbackHandler
from langchain_core.runnables import Runnable
from pydantic import BaseModel, Field
from sqlalchemy import select, text

from ..core.errors import BadRequestError, RateLimitError, UnauthorizedError
from ..db.models import AIReport, CoachingPlan
from ..db.session import Database
from ..providers.base import utcnow
from ..schemas.models import (
    ContestAutopsyMetrics,
    ContestCoachReport,
    PlatformId,
    ProblemCandidate,
    RecommendedProblem,
)
from .analytics_service import AnalyticsService, AutopsyResult, _judged
from .coaching_graph import Decision, Practice, coaching_graph, contest_facts, build_anonymized_prompt

log = logging.getLogger(__name__)

CoachProvider = Literal["gemini", "groq", "deterministic"]
DAILY_COACH_LIMIT = 5
COACH_LIMIT_MESSAGE = "AI Coach limit reached (5 contest analyses per day). Cached analyses remain unlimited."


class _LLMCoachDraft(BaseModel):
    day_tasks: list[str | None] = Field(default_factory=list)
    question: str | None = None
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
) -> tuple | None:
    """Build structured-output runnable with Gemini primary -> Groq fallback."""
    gemini_key = gemini_api_key.strip()
    groq_key = groq_api_key.strip()
    models = []
    if gemini_key:
        from langchain_google_genai import ChatGoogleGenerativeAI
        models.append(("gemini", ChatGoogleGenerativeAI(
            model=gemini_model, google_api_key=gemini_key, temperature=0.3,
            timeout=timeout_seconds, max_retries=1)))
    if groq_key:
        from langchain_groq import ChatGroq
        models.append(("groq", ChatGroq(
            model=groq_model, groq_api_key=groq_key, temperature=0.3,
            timeout=timeout_seconds, max_retries=0)))

    def structured(schema):
        branches = [model.with_structured_output(schema).with_config(tags=[name])
                    for name, model in models]
        return branches[0].with_fallbacks(branches[1:]) if len(branches) > 1 else branches[0]

    return (structured(Decision), structured(Practice)) if models else None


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
    target = m.next_unsolved_upsolve_target
    task = f"{target.problem_id} ({target.name})" if target else "your contest solution"
    focus = next((p for p in m.problem_breakdown if target and p.problem_id == target.problem_id), None)
    failure = next((v for v in (focus.verdicts if focus else []) if v not in ("AC", "OK")), "")
    diagnose = {
        "TIME_LIMIT_EXCEEDED": "Estimate the operation count at maximum input and remove the slowest loop.",
        "TLE": "Compare the worst-case operation count with the time limit.",
        "WRONG_ANSWER": "Find the smallest counterexample by comparing with a brute-force solution.",
        "WA": "Find the smallest counterexample by comparing with a brute-force solution.",
        "RUNTIME_ERROR": "Trace array bounds and empty inputs with a debugger.",
    }.get(failure, "Write the key invariant and test it on three boundary cases.")
    action = "Upsolve" if target else "Review"
    steps = [
        f"{action} {task} in 40 minutes. If stuck, read one hint, then close it and finish independently.",
        f"Test {task} for 25 minutes. {diagnose}",
    ]
    fallback = [
        f"Run a 30-minute sprint on {task} from a blank file. Compare with yesterday’s solution.",
        f"Spend 25 minutes proving why {task} works. Identify one input that breaks a simpler approach.",
        f"Retest {task} in 20 minutes. Check minimum, maximum and repeated inputs before submitting.",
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


def build_deterministic_draft(autopsy: AutopsyResult, *, stretch_first=False) -> _LLMCoachDraft:
    m = autopsy.metrics

    def practice(c: ProblemCandidate) -> RecommendedProblem:
        return RecommendedProblem(problem_id=c.problem_id, name=c.name, rating=c.rating,
                                  tags=c.tags, url=c.url, reason=autopsy.candidate_reasons.get(c.url, ""))

    target = m.next_unsolved_upsolve_target
    drills = [practice(c) for c in autopsy.candidates if not target or c.problem_id != target.problem_id]
    drills.sort(key=lambda c: c.rating or 0)
    if stretch_first and m.user_rating:
        drills.sort(key=lambda c: (c.rating or 0) < m.user_rating + 100)
    # Retest days are separate work. One AC should only close the original assignment.
    day_tasks = [target.problem_id if target else None, None] + [c.problem_id for c in drills[:3]]
    day_tasks.extend([None] * (7 - len(day_tasks)))
    return _LLMCoachDraft(
        headline=_deterministic_headline(m),
        rank_cost_analysis=_deterministic_rank_cost(m),
        immediate_upsolve=practice(target) if target else None,
        seven_day_micro_plan=_build_deterministic_plan(m, drills),
        day_tasks=day_tasks,
        recommended_problems=drills,
    )


def sanitize_llm_draft(state, autopsy, catalog, completed):
    clean = build_deterministic_draft(autopsy)
    choice = state["decision"]
    clean.headline = choice.goal
    clean.rank_cost_analysis = choice.reason
    if choice.action == "ask":
        clean.question = choice.question
        return clean

    practice = state["practice"]
    picks = [p.id for p in practice.picks]
    if len(set(picks)) != len(picks) or not set(picks) <= catalog.keys():
        raise ValueError("Invalid picks")
    tasks = {key: catalog[key] for key in picks}
    if clean.immediate_upsolve and len(completed) < 7:
        tasks["U"] = clean.immediate_upsolve
    order = [day.task for day in practice.days if day.task is not None]
    if sorted(order) != sorted(tasks) or [key for key in order if key != "U"] != picks:
        raise ValueError("Schedule does not match assignments")
    if any(practice.days[i].task is not None for i in completed):
        raise ValueError("Cannot reassign completed days")
    clean.recommended_problems = [
        RecommendedProblem(**catalog[p.id].model_dump(exclude={"platform_id"}), reason=p.reason)
        for p in practice.picks
    ]
    clean.seven_day_micro_plan = []
    clean.day_tasks = []
    for i, day in enumerate(practice.days):
        task = tasks.get(day.task)
        clean.day_tasks.append(task.problem_id if task else None)
        label = f"{task.problem_id} ({task.name}) · " if task else ""
        clean.seven_day_micro_plan.append(f"Day {i+1}: {label}{day.objective} Check: {day.check}")
    return clean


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


async def _generate_draft(llm, autopsy, facts, completed):
    guidance = facts.get("progress", {}).get("guidance", "")
    rules = build_deterministic_draft(autopsy, stretch_first=guidance.startswith("Consider a stretch"))
    if llm is None:
        return rules, "deterministic"
    spy = _ProviderSpyCallback()
    catalog = {f"P{i+1}": c for i, c in enumerate(autopsy.eligible)}
    try:
        if isinstance(llm, tuple):
            # Leave time for the web client to receive the fallback if both providers stall.
            async with asyncio.timeout(42):
                state = await coaching_graph.ainvoke(dict(
                    facts=facts, models=llm, callbacks=[spy],
                    catalog={k: dict(rating=c.rating, tags=c.tags) for k, c in catalog.items()}))
            draft = sanitize_llm_draft(state, autopsy, catalog, completed)
        else:
            # Older injected narrative-only providers cannot assign problems.
            raw = await llm.ainvoke(build_anonymized_prompt(facts), config={"callbacks": [spy]})
            legacy = _LLMCoachDraft.model_validate(raw)
            draft = rules.model_copy(update=dict(headline=legacy.headline, rank_cost_analysis=legacy.rank_cost_analysis))
        return draft, spy.provider or "gemini"
    except Exception:
        log.warning("AI service unavailable or plan invalid. Returning calculated feedback.")
        return rules, "deterministic"


def progress_summary(autopsy, assigned, previous, completed, task_id):
    attempts = {key: [] for key in assigned}
    for sub in sorted(autopsy.submissions, key=lambda s: s.timestamp_sec):
        if sub.problem_id not in assigned or sub.timestamp_sec < assigned[sub.problem_id] or not _judged(sub):
            continue
        rows = attempts[sub.problem_id]
        if not rows or not rows[-1].is_ac:
            rows.append(sub)
    solved = {key for key, rows in attempts.items() if rows and rows[-1].is_ac}
    completed.update(i for i, key in enumerate(previous.day_tasks) if key in solved)
    manually_done = {previous.day_tasks[i] for i in completed}
    untouched = sum(not rows and pid not in manually_done for pid, rows in attempts.items())
    timeouts = sum(s.verdict in ("TLE", "TIME_LIMIT_EXCEEDED") for rows in attempts.values() for s in rows)
    first = sum(len(attempts[k]) == 1 for k in solved)
    guidance = ""
    if timeouts >= 2:
        guidance = "Check complexity. How many operations run at the maximum input size?"
    elif untouched >= 3:
        guidance = "What got in the way of starting the assigned tasks?"
    elif first >= 2 and first == len(solved) and all(len(rows) <= 1 for rows in attempts.values()):
        guidance = "Consider a stretch task on a missed topic after first-try solves."
    referenced = next((p for p in [previous.immediate_upsolve, *previous.recommended_problems,
                       *previous.stretch_problems] if p and p.problem_id == task_id), None)
    return dict(untouched=untouched, timeouts=timeouts, first_try=first, solved=len(solved),
                completed_days=[i+1 for i in sorted(completed)], guidance=guidance,
                referenced=dict(tags=referenced.tags, rating=referenced.rating) if referenced else None)


def preserve_progress(report, previous, completed, pause):
    """Leave finished days in place and fit new work into the remaining slots."""
    report.completed_days = sorted(completed)
    if pause:
        report.seven_day_micro_plan = previous.seven_day_micro_plan.copy()
        report.day_tasks = previous.day_tasks.copy()
        finished = {previous.day_tasks[i] for i in completed}
        report.recommended_problems = [p for p in previous.recommended_problems if p.problem_id not in finished]
        report.stretch_problems = [p for p in previous.stretch_problems if p.problem_id not in finished]
    elif completed and (report.provider == "deterministic" or report.coach_question):
        # The rules build a full week. Move new assignments past occupied slots.
        steps = iter(zip(report.seven_day_micro_plan.copy(), report.day_tasks.copy()))
        for i in range(7):
            if i not in completed:
                text, report.day_tasks[i] = next(steps)
                report.seven_day_micro_plan[i] = f"Day {i+1}: " + text.partition(": ")[2]
    for i in completed:
        report.seven_day_micro_plan[i] = previous.seven_day_micro_plan[i]
        report.day_tasks[i] = previous.day_tasks[i]
    if len(completed) == 7:
        report.headline = "All seven days complete"
        report.coach_question = None
        report.immediate_upsolve = None
        report.recommended_problems = []
        report.stretch_problems = []


async def save_assignment(db, key, report, prior, assigned):
    now = int(utcnow().timestamp())
    active = {pid: assigned.get(pid, now) for i, pid in enumerate(report.day_tasks)
              if pid and i not in report.completed_days}
    async with db.session() as session:
        row = await session.get(CoachingPlan, key)
        if (row.revision if row else None) != (prior.revision if prior else None):
            raise BadRequestError("Plan changed. Open this review again.")
        if not row:
            row = CoachingPlan(account_id=key[0], platform=key[1], handle=key[2], contest=key[3])
            session.add(row)
        report.plan_revision = (row.revision or 0) + 1
        row.report_json = report.model_dump_json(by_alias=True)
        row.assigned_json = json.dumps(active)
        try:
            await session.commit()
        except (IntegrityError, StaleDataError):
            raise BadRequestError("Plan changed. Open this review again.") from None


class CoachService:
    def __init__(
        self,
        *,
        analytics: AnalyticsService,
        db: Database,
        llm: tuple | Runnable | None = None,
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
        reflection: str | None = None,
        task_id: str | None = None,
        plan_revision: int | None = None,
        cache_only: bool = False,
        review_progress: bool = False,
        completed_days: list[int] | None = None,
    ) -> ContestCoachReport:
        clean_handle = handle.strip()
        clean_cid = contest_id.strip()

        if platform_id == "leetcode":
            result = await self._analytics.leetcode_result(clean_handle, clean_cid)
            return ContestCoachReport(
                platform_id=platform_id, handle=clean_handle, contest_id=clean_cid, analysis_version=4,
                headline=result.event, contest_result=result,
                rank_cost_analysis="Deeper AI analysis is unavailable for LeetCode. Only contest history is verified.",
                metrics=ContestAutopsyMetrics(platform_id=platform_id, handle=clean_handle,
                                              contest_id=clean_cid, contest_name=result.event),
            )

        personal = reflection is not None or review_progress
        key = (account_id, platform_id, clean_handle.lower(), clean_cid)
        prior = previous = None
        assigned = {}
        completed = set()
        if account_id:
            async with self._db.session() as session:
                prior = await session.get(CoachingPlan, key)
            if prior:
                previous = ContestCoachReport.model_validate_json(prior.report_json)
        if cache_only and (personal or force_regenerate):
            raise BadRequestError("Open the saved plan before changing it.")
        if personal:
            if not account_id:
                raise UnauthorizedError("Sign in to adapt your plan.")
            if not previous or plan_revision != prior.revision or force_regenerate:
                raise BadRequestError("Plan changed. Open this review again.")
            assigned = json.loads(prior.assigned_json)
            completed = set(previous.completed_days) | set(completed_days or [])
            if any(i < 0 or i >= len(previous.day_tasks) for i in completed):
                raise BadRequestError("Invalid practice day.")
            if task_id and not any(pid == task_id and i not in completed
                                   for i, pid in enumerate(previous.day_tasks)):
                raise BadRequestError("Choose an active task in this plan.")
            if reflection is not None and not reflection.strip():
                raise BadRequestError("Describe what happened first.")
        elif task_id or completed_days or plan_revision:
            raise BadRequestError("Task feedback requires a personal review.")
        elif account_id and not force_regenerate:
            cached = await _load_cached_report(self._db, platform_id, clean_handle, clean_cid)
            if cached and cached.analysis_version >= 4:
                if previous and previous.analysis_version >= 4:
                    return previous.model_copy(update={"cached": True})
                await save_assignment(self._db, key, cached, prior, {})
                return cached

        if cache_only:
            raise BadRequestError("No saved plan found. Analyze the contest to create one.")
        autopsy = await self._analytics.build_autopsy(platform_id, clean_handle, clean_cid)
        progress = progress_summary(autopsy, assigned, previous, completed, task_id) if personal else None
        if completed:
            finished = {previous.day_tasks[i] for i in completed}
            autopsy.eligible = [p for p in autopsy.eligible if p.problem_id not in finished]
            autopsy.candidates = [p for p in autopsy.candidates if p.problem_id not in finished]
            target = autopsy.metrics.next_unsolved_upsolve_target
            if target and target.problem_id in finished:
                autopsy.metrics.next_unsolved_upsolve_target = None
        facts = contest_facts(autopsy, reflection, task_id, progress)
        llm = self._llm if account_id else None
        pause = progress and not reflection and progress["guidance"].endswith("?")
        if llm is not None and not pause and len(completed) < 7:
            await self._reserve_review(account_id)
        else:
            llm = None
        clean_draft, provider = await _generate_draft(llm, autopsy, facts, completed)

        m = autopsy.metrics
        missed = {tag.lower() for p in m.problem_breakdown if not p.solved for tag in p.tags if not tag.startswith("*")}
        stretch = [c for c in clean_draft.recommended_problems
                   if m.user_rating and c.rating and 100 <= c.rating - m.user_rating <= 200
                   and any(tag.lower() in missed for tag in c.tags)]
        report = ContestCoachReport(
            platform_id=platform_id,
            handle=clean_handle,
            contest_id=clean_cid,
            analysis_version=4,
            coach_question=clean_draft.question,
            day_tasks=clean_draft.day_tasks,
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
        if personal:
            report.progress_note = f"{progress['solved']} accepted since assignment · {progress['untouched']} untouched"
            if pause:
                report.coach_question = progress["guidance"]
            elif progress["guidance"] and not reflection:
                report.progress_note += " · " + progress["guidance"]
            preserve_progress(report, previous, completed, pause)
        elif account_id:
            await _save_report(self._db, report)
        if account_id:
            await save_assignment(self._db, key, report, prior, assigned)
        return report
