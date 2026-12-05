"""LangGraph 4-node state machine with bounded self-correcting grounding loop for AI Coach."""

from __future__ import annotations

import json
import logging
from typing import Any, Dict, List, Literal, Optional, TypedDict

from langchain_core.callbacks import AsyncCallbackHandler
from langchain_core.runnables import Runnable
from langgraph.graph import END, START, StateGraph
from pydantic import BaseModel, Field

from ..core.rate_limit import SlidingWindowRateLimiter
from ..db.repositories import AIReportRepository, InMemoryAIReportRepository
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
MAX_GROUNDING_ATTEMPTS = 2


class _LLMCoachDraft(BaseModel):
    headline: str
    rank_cost_analysis: str
    immediate_upsolve: Optional[RecommendedProblem] = None
    seven_day_micro_plan: List[str] = Field(default_factory=list)
    recommended_problems: List[RecommendedProblem] = Field(default_factory=list)


class CoachState(TypedDict, total=False):
    platform_id: PlatformId
    handle: str
    contest_id: str
    rate_limit_key: Optional[str]
    force_regenerate: bool
    autopsy: AutopsyResult
    draft: _LLMCoachDraft
    provider: CoachProvider
    attempt: int
    validation_errors: List[str]
    validation_feedback: Optional[str]
    used_fallback: bool
    final_report: ContestCoachReport


class _ProviderSpyCallback(AsyncCallbackHandler):
    """Capture which tagged LCEL branch (`gemini` vs `groq`) succeeded inside `with_fallbacks`."""

    def __init__(self) -> None:
        self.provider: Optional[str] = None

    async def on_chain_end(
        self, outputs: Any, *, tags: Optional[List[str]] = None, **kwargs: Any
    ) -> None:
        for tag in tags or ():
            if tag in ("gemini", "groq"):
                self.provider = tag


def build_anonymized_prompt(
    autopsy: AutopsyResult,
    *,
    validation_feedback: Optional[str] = None,
) -> str:
    """Build a strict PII-free prompt containing only metrics + verified candidate URLs."""
    m = autopsy.metrics
    payload = {
        "contest": {
            "platform": m.platform_id,
            "contest_id": m.contest_id,
            "name": m.contest_name,
            "user_rating": m.user_rating,
            "solved_count": m.solved_count,
            "total_problems": m.total_problems,
            "time_to_first_ac_minutes": m.time_to_first_ac_minutes,
            "total_penalty_minutes_lost": m.total_penalty_minutes_lost,
            "weakest_tags": m.weakest_tags,
            "next_unsolved_upsolve_target": (
                m.next_unsolved_upsolve_target.model_dump(mode="json")
                if m.next_unsolved_upsolve_target is not None
                else None
            ),
            "problem_breakdown": [
                {
                    "problem_id": p.problem_id,
                    "index": p.index,
                    "rating": p.rating,
                    "tags": p.tags,
                    "solved": p.solved,
                    "wrong_submissions": p.wrong_submissions,
                    "penalty_minutes_lost": p.penalty_minutes_lost,
                }
                for p in m.problem_breakdown
            ],
        },
        "verified_candidates": [c.model_dump(mode="json") for c in autopsy.candidates],
    }
    prompt = (
        "Analyze this competitive programming contest performance and create an actionable recovery plan.\n"
        "RULES:\n"
        "1. Reference ONLY problem_id and url values that appear verbatim in verified_candidates "
        "or next_unsolved_upsolve_target.\n"
        "2. Never invent any external URL.\n"
        "3. Provide a sharp headline, concise rank_cost_analysis, immediate_upsolve, 7 bullet items in "
        "seven_day_micro_plan, and 3-5 items in recommended_problems.\n\n"
        f"DATA:\n{json.dumps(payload)}"
    )
    if validation_feedback:
        prompt += f"\n\nCORRECTION REQUIRED FROM PREVIOUS ATTEMPT:\n{validation_feedback}"
    return prompt


def _allowed_candidates(autopsy: AutopsyResult) -> List[ProblemCandidate]:
    allowed = list(autopsy.candidates)
    target = autopsy.metrics.next_unsolved_upsolve_target
    if target is not None and all(c.url != target.url for c in allowed):
        allowed.insert(0, target)
    return allowed


def find_grounding_errors(draft: _LLMCoachDraft, autopsy: AutopsyResult) -> List[str]:
    """Return exact mismatch descriptions for any unverified URL or problem_id."""
    by_url = {c.url: c.problem_id for c in _allowed_candidates(autopsy)}
    errors: List[str] = []

    def _check(label: str, item: Optional[RecommendedProblem]) -> None:
        if item is None:
            return
        url = item.url.strip()
        expected_id = by_url.get(url)
        if expected_id is None:
            errors.append(f"{label} URL '{url}' is not in verified_candidates.")
        elif item.problem_id and item.problem_id != expected_id:
            errors.append(
                f"{label} problem_id '{item.problem_id}' does not match '{expected_id}' for URL '{url}'."
            )

    _check("immediate_upsolve", draft.immediate_upsolve)
    for idx, rec in enumerate(draft.recommended_problems):
        _check(f"recommended_problems[{idx}]", rec)
    return errors


def sanitize_llm_draft(draft: _LLMCoachDraft, autopsy: AutopsyResult) -> _LLMCoachDraft:
    """Enforce zero URL/problem_id hallucinations against the verified candidate set."""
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
            reason=item.reason.strip() or f"Targets {', '.join(cand.tags[:2]) or 'upsolve accuracy'}",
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
            reason="Next unsolved contest problem in contest order.",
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
                    reason=f"Verified {cand.rating or ''} practice targeting {', '.join(cand.tags[:2]) or 'contest gaps'}.".strip(),
                )
            )
            seen.add(cand.url)

    plan = [step.strip() for step in draft.seven_day_micro_plan if step.strip()][:7]
    return _LLMCoachDraft(
        headline=draft.headline.strip() or _deterministic_headline(m),
        rank_cost_analysis=draft.rank_cost_analysis.strip() or _deterministic_rank_cost(m),
        immediate_upsolve=immediate,
        seven_day_micro_plan=plan or _build_deterministic_plan(m),
        recommended_problems=recs[:5],
    )


def _deterministic_headline(m: ContestAutopsyMetrics) -> str:
    if m.total_penalty_minutes_lost >= 40:
        return f"Penalty bleed cost {m.total_penalty_minutes_lost}m despite {m.solved_count} solves"
    if m.solved_count == 0:
        next_id = m.next_unsolved_upsolve_target.problem_id if m.next_unsolved_upsolve_target else "A"
        return f"Zero solves logged — focus on opening Problem {next_id} cleanup"
    return f"{m.solved_count}/{max(m.solved_count, m.total_problems)} solved · {m.total_penalty_minutes_lost}m penalty lost"


def _deterministic_rank_cost(m: ContestAutopsyMetrics) -> str:
    first_ac = f"{m.time_to_first_ac_minutes:.1f}m" if m.time_to_first_ac_minutes is not None else "N/A"
    weak = ", ".join(m.weakest_tags[:3]) if m.weakest_tags else "core implementation"
    return (
        f"Time to first AC was {first_ac}, with {m.total_penalty_minutes_lost} penalty minutes lost "
        f"to non-AC submissions. Primary weakness signals appeared in {weak}."
    )


def _build_deterministic_plan(m: ContestAutopsyMetrics) -> List[str]:
    weak = m.weakest_tags[0] if m.weakest_tags else "implementation"
    next_id = m.next_unsolved_upsolve_target.problem_id if m.next_unsolved_upsolve_target else "next contest task"
    lo = max(800, m.user_rating or 1200)
    hi = lo + 200
    return [
        f"Day 1: Upsolve {next_id} without reading editorial for 35 minutes.",
        f"Day 2: Solve 2 {weak} problems rated {lo}–{hi} with edge-case stress checks.",
        "Day 3: Review every wrong submission verdict and write a pre-submit checklist.",
        f"Day 4: Timed 45m sprint on 2 unseen problems in {lo}–{hi}.",
        f"Day 5: Drill {weak} patterns focusing on first-attempt AC discipline.",
        "Day 6: Run a 90m virtual mini-mashup and enforce zero WA on first two tasks.",
        "Day 7: Light review of saved editorial tricks + rest before next rated round.",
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
            reason="First unsolved problem in contest order.",
        )
    recs = [
        RecommendedProblem(
            problem_id=c.problem_id,
            name=c.name,
            rating=c.rating,
            tags=list(c.tags),
            url=c.url,
            reason=f"Verified problem matching {m.user_rating or 1200}+200 and {', '.join(c.tags[:2]) or 'contest recovery'}.",
        )
        for c in autopsy.candidates[:5]
    ]
    return _LLMCoachDraft(
        headline=_deterministic_headline(m),
        rank_cost_analysis=_deterministic_rank_cost(m),
        immediate_upsolve=immediate,
        seven_day_micro_plan=_build_deterministic_plan(m),
        recommended_problems=recs,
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


def build_coach_graph(
    *,
    analytics: AnalyticsService,
    report_repo: AIReportRepository | InMemoryAIReportRepository,
    coach_llm: Optional[Runnable[Any, Any]] = None,
    rate_limiter: Optional[SlidingWindowRateLimiter] = None,
):
    """Compile the 4-node AI Coach LangGraph state machine."""

    async def prepare_context(state: CoachState) -> Dict[str, Any]:
        clean_handle = state["handle"].strip()
        clean_cid = state["contest_id"].strip()
        if not state.get("force_regenerate", False):
            cached = await report_repo.get(state["platform_id"], clean_handle, clean_cid)
            if cached is not None:
                return {"final_report": cached}

        rate_limit_key = state.get("rate_limit_key")
        if rate_limiter is not None and rate_limit_key:
            await rate_limiter.enforce(
                f"coach:{rate_limit_key}:{state['platform_id']}:{clean_handle.lower()}",
                limit=2,
                window_seconds=86400,
                message="AI Coach limit reached (2 contest reviews per day). Cached reviews remain unlimited.",
            )

        autopsy = await analytics.build_autopsy(state["platform_id"], clean_handle, clean_cid)
        return {
            "handle": clean_handle,
            "contest_id": clean_cid,
            "autopsy": autopsy,
            "attempt": 0,
            "used_fallback": False,
            "validation_errors": [],
            "validation_feedback": None,
        }

    async def generate_report(state: CoachState) -> Dict[str, Any]:
        autopsy = state["autopsy"]
        attempt = state.get("attempt", 0) + 1
        if coach_llm is None or state.get("used_fallback", False):
            return {
                "draft": build_deterministic_draft(autopsy),
                "provider": "deterministic",
                "used_fallback": True,
                "attempt": attempt,
            }

        prompt = build_anonymized_prompt(
            autopsy,
            validation_feedback=state.get("validation_feedback"),
        )
        spy = _ProviderSpyCallback()
        try:
            raw = await coach_llm.ainvoke(prompt, config={"callbacks": [spy]})
            draft = _coerce_draft(raw)
        except Exception as exc:
            log.warning("Coach LLM runnable failed after fallbacks; using deterministic coach: %r", exc)
            return {
                "draft": build_deterministic_draft(autopsy),
                "provider": "deterministic",
                "used_fallback": True,
                "attempt": attempt,
            }

        chosen: CoachProvider = "gemini"
        if spy.provider in ("gemini", "groq"):
            chosen = spy.provider  # type: ignore[assignment]
        elif isinstance(raw, ContestCoachReport) and raw.provider in ("gemini", "groq"):
            chosen = raw.provider
        return {
            "draft": draft,
            "provider": chosen,
            "used_fallback": False,
            "attempt": attempt,
        }

    async def validate_grounding(state: CoachState) -> Dict[str, Any]:
        if state.get("used_fallback", False):
            return {"validation_errors": [], "validation_feedback": None}

        autopsy = state["autopsy"]
        errors = find_grounding_errors(state["draft"], autopsy)
        if not errors:
            return {"validation_errors": [], "validation_feedback": None}

        allowed_summary = ", ".join(
            f"{c.problem_id}={c.url}" for c in _allowed_candidates(autopsy)[:12]
        )
        feedback = (
            "Invalid problem references detected: "
            + " | ".join(errors)
            + f". Replace every unverified item strictly from: [{allowed_summary}]."
        )
        return {"validation_errors": errors, "validation_feedback": feedback}

    async def finalize_and_persist(state: CoachState) -> Dict[str, Any]:
        autopsy = state["autopsy"]
        clean_draft = sanitize_llm_draft(state["draft"], autopsy)
        report = ContestCoachReport(
            platform_id=state["platform_id"],
            handle=state["handle"],
            contest_id=state["contest_id"],
            headline=clean_draft.headline,
            rank_cost_analysis=clean_draft.rank_cost_analysis,
            immediate_upsolve=clean_draft.immediate_upsolve,
            seven_day_micro_plan=clean_draft.seven_day_micro_plan,
            recommended_problems=clean_draft.recommended_problems,
            metrics=autopsy.metrics,
            provider=state.get("provider", "deterministic"),
            cached=False,
            created_at=utcnow(),
        )
        await report_repo.save(report)
        return {"final_report": report}

    def _route_after_prepare(state: CoachState) -> str:
        return "done" if state.get("final_report") is not None else "generate"

    def _route_after_validate(state: CoachState) -> str:
        if state.get("validation_errors") and state.get("attempt", 0) < MAX_GROUNDING_ATTEMPTS:
            return "retry"
        return "finalize"

    graph = StateGraph(CoachState)
    graph.add_node("prepare_context", prepare_context)
    graph.add_node("generate_report", generate_report)
    graph.add_node("validate_grounding", validate_grounding)
    graph.add_node("finalize_and_persist", finalize_and_persist)

    graph.add_edge(START, "prepare_context")
    graph.add_conditional_edges(
        "prepare_context",
        _route_after_prepare,
        {"done": END, "generate": "generate_report"},
    )
    graph.add_edge("generate_report", "validate_grounding")
    graph.add_conditional_edges(
        "validate_grounding",
        _route_after_validate,
        {"retry": "generate_report", "finalize": "finalize_and_persist"},
    )
    graph.add_edge("finalize_and_persist", END)
    return graph.compile()
