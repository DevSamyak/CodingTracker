"""LangChain + LangGraph AI Coach service with zero-key local fallback."""

from __future__ import annotations

from typing import Any, Optional

from langchain_core.runnables import Runnable

from ..core.rate_limit import SlidingWindowRateLimiter
from ..db.repositories import AIReportRepository, InMemoryAIReportRepository
from ..schemas.models import ContestCoachReport, PlatformId
from .analytics_service import AnalyticsService
from .coach_graph import (  # noqa: F401 - re-exported for service/test convenience
    _LLMCoachDraft,
    build_anonymized_prompt,
    build_coach_graph,
    build_deterministic_draft,
    sanitize_llm_draft,
)


def build_coach_llm(
    *,
    gemini_api_key: str = "",
    groq_api_key: str = "",
    gemini_model: str = "gemini-2.5-flash",
    groq_model: str = "llama-3.3-70b-versatile",
    timeout_seconds: float = 20.0,
) -> Optional[Runnable[Any, Any]]:
    """Build LCEL structured-output runnable with Gemini primary -> Groq fallback."""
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
            .with_structured_output(ContestCoachReport)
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
            .with_structured_output(ContestCoachReport)
            .with_config(tags=["groq"])
        )

    if primary is not None and fallback is not None:
        return primary.with_fallbacks([fallback])
    return primary or fallback


class CoachService:
    def __init__(
        self,
        *,
        analytics: AnalyticsService,
        report_repo: AIReportRepository | InMemoryAIReportRepository,
        llm: Optional[Runnable[Any, Any]] = None,
        rate_limiter: Optional[SlidingWindowRateLimiter] = None,
    ):
        self._analytics = analytics
        self._reports = report_repo
        self._llm = llm
        self._limiter = rate_limiter
        self._graph = build_coach_graph(
            analytics=analytics,
            report_repo=report_repo,
            coach_llm=llm,
            rate_limiter=rate_limiter,
        )

    async def contest_review(
        self,
        *,
        platform_id: PlatformId,
        handle: str,
        contest_id: str,
        rate_limit_key: Optional[str] = None,
        force_regenerate: bool = False,
    ) -> ContestCoachReport:
        result = await self._graph.ainvoke(
            {
                "platform_id": platform_id,
                "handle": handle,
                "contest_id": contest_id,
                "rate_limit_key": rate_limit_key,
                "force_regenerate": force_regenerate,
            }
        )
        return result["final_report"]
