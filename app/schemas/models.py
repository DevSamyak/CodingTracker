"""API schemas. JSON uses camelCase to mirror Krono's TypeScript types."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Dict, List, Literal, Optional

from pydantic import BaseModel, ConfigDict, Field
from pydantic.alias_generators import to_camel

PlatformId = Literal["codeforces", "leetcode", "codechef", "atcoder"]
ContestPhase = Literal["upcoming", "running", "finished"]


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


class CamelModel(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, populate_by_name=True)


class Badge(CamelModel):
    id: str
    name: str
    icon: Optional[str] = None
    description: Optional[str] = None


class UnifiedProfile(CamelModel):
    id: str  # "codeforces:tourist"
    platform_id: PlatformId
    username: str
    display_name: Optional[str] = None
    avatar: Optional[str] = None
    rating: int = 0
    max_rating: int = 0
    rank: Optional[str] = None
    global_rank: Optional[int] = None
    top_percentage: Optional[float] = None
    problems_solved: int = 0
    total_submissions: int = 0
    total_contests: int = 0
    badges: List[Badge] = Field(default_factory=list)
    last_updated: datetime
    is_stale: bool = False
    stale: bool = False
    synced_at: Optional[datetime] = None
    degraded_providers: List[str] = Field(default_factory=list)


class Contest(CamelModel):
    id: str
    external_id: str
    platform_id: PlatformId
    name: str
    start_time: datetime
    end_time: datetime
    duration_seconds: int
    url: str
    is_rated: bool = True
    phase: ContestPhase = "upcoming"


class ProviderWarning(CamelModel):
    platform_id: PlatformId
    message: str


class ContestsResponse(CamelModel):
    contests: List[Contest]
    warnings: List[ProviderWarning] = Field(default_factory=list)
    fetched_at: datetime
    degraded_providers: List[str] = Field(default_factory=list)
    stale: bool = False
    synced_at: Optional[datetime] = None


class ContestResult(CamelModel):
    """One contest in a user's history."""

    event: str
    contest_id: Optional[str] = None
    date: Optional[datetime] = None
    place: int = 0
    rating_change: Optional[int] = None
    new_rating: Optional[int] = None


class RatingPoint(CamelModel):
    date: datetime
    rating: int
    label: Optional[str] = None


class RatingHistoryResponse(CamelModel):
    platform_id: PlatformId
    handle: str
    points: List[RatingPoint]


class ContestHistoryResponse(CamelModel):
    platform_id: PlatformId
    handle: str
    entries: List[ContestResult]


class ActivityResponse(CamelModel):
    platform_id: PlatformId
    handle: str
    days: Dict[str, int]  # "YYYY-MM-DD" -> solved/accepted count
    total: int


class Potd(CamelModel):
    platform: Literal["leetcode"]
    title: str
    url: str
    difficulty: str  # Easy | Medium | Hard | Unknown
    date: str


class PotdResponse(CamelModel):
    leetcode: Optional[Potd] = None


class BatchItem(CamelModel):
    platform_id: PlatformId
    handle: str = Field(min_length=1, max_length=64)


class BatchRequest(CamelModel):
    items: List[BatchItem] = Field(min_length=1, max_length=25)


class BatchResult(CamelModel):
    platform_id: PlatformId
    handle: str
    profile: Optional[UnifiedProfile] = None
    error: Optional[str] = None


class BatchResponse(CamelModel):
    results: List[BatchResult]
    degraded_providers: List[str] = Field(default_factory=list)
    stale: bool = False
    synced_at: datetime = Field(default_factory=_utcnow)


class ProblemCandidate(CamelModel):
    platform_id: PlatformId
    problem_id: str
    name: str
    rating: Optional[int] = None
    tags: List[str] = Field(default_factory=list)
    url: str


class RecommendedProblem(CamelModel):
    problem_id: str
    name: str
    rating: Optional[int] = None
    tags: List[str] = Field(default_factory=list)
    url: str
    reason: str = ""


class ProblemAttemptBreakdown(CamelModel):
    problem_id: str
    index: str
    name: str
    rating: Optional[int] = None
    tags: List[str] = Field(default_factory=list)
    url: str
    solved: bool = False
    attempts: int = 0
    wrong_submissions: int = 0
    verdicts: List[str] = Field(default_factory=list)
    time_to_ac_minutes: Optional[float] = None
    penalty_minutes_lost: int = 0


class TopicBandStat(CamelModel):
    tag: str
    rating_band: str
    attempted: int
    solved: int
    wrong_attempts: int
    accuracy_pct: float


class PerformanceTrend(CamelModel):
    tier: Literal[
        "Exceptional",
        "Better than last round",
        "On par",
        "Slightly lagged",
        "First round",
    ] = "On par"
    is_first_contest: bool = False
    previous_contest_id: Optional[str] = None
    previous_contest_name: Optional[str] = None
    previous_solved_count: Optional[int] = None
    delta_solved: Optional[int] = None
    delta_rating: Optional[int] = None
    delta_wrong_submissions: Optional[int] = None
    summary: str = ""


class ContestAutopsyMetrics(CamelModel):
    platform_id: PlatformId
    handle: str
    contest_id: str
    contest_name: str
    user_rating: int = 0
    solved_count: int = 0
    total_problems: int = 0
    attempted_count: int = 0
    solve_accuracy_pct: Optional[float] = None
    wrong_submissions: int = 0
    time_to_first_ac_minutes: Optional[float] = None
    last_ac_minutes: Optional[float] = None
    contest_duration_minutes: Optional[int] = None
    total_penalty_minutes_lost: int = 0
    performance_trend: Optional[PerformanceTrend] = None
    next_unsolved_upsolve_target: Optional[ProblemCandidate] = None
    weakest_tags: List[str] = Field(default_factory=list)
    topic_accuracy_matrix: List[TopicBandStat] = Field(default_factory=list)
    problem_breakdown: List[ProblemAttemptBreakdown] = Field(default_factory=list)


class CoachContestReviewRequest(CamelModel):
    platform_id: PlatformId
    handle: str = Field(min_length=1, max_length=64)
    contest_id: str = Field(min_length=1, max_length=64)
    force_regenerate: bool = False
    reflection: Optional[str] = Field(default=None, min_length=1, max_length=400)
    task_id: Optional[str] = Field(default=None, max_length=64)
    plan_revision: Optional[int] = Field(default=None, ge=1)
    cache_only: bool = False
    review_progress: bool = False
    completed_days: List[int] = Field(default_factory=list, max_length=7)


class ContestCoachReport(CamelModel):
    platform_id: PlatformId
    handle: str
    contest_id: str
    analysis_version: int = 1
    coach_question: Optional[str] = None
    plan_revision: Optional[int] = None
    day_tasks: List[Optional[str]] = Field(default_factory=list)
    completed_days: List[int] = Field(default_factory=list)
    progress_note: str = ""
    contest_result: Optional[ContestResult] = None
    stretch_problems: List[RecommendedProblem] = Field(default_factory=list)
    headline: str
    rank_cost_analysis: str
    immediate_upsolve: Optional[RecommendedProblem] = None
    seven_day_micro_plan: List[str] = Field(default_factory=list)
    recommended_problems: List[RecommendedProblem] = Field(default_factory=list)
    metrics: ContestAutopsyMetrics
    provider: Literal["gemini", "groq", "deterministic"] = "deterministic"
    cached: bool = False
    created_at: datetime = Field(default_factory=_utcnow)


class CatalogSyncResponse(CamelModel):
    synced_at: datetime
    codeforces_count: int = 0
    atcoder_count: int = 0
    total_upserted: int = 0
    warnings: List[str] = Field(default_factory=list)
