from __future__ import annotations

from fastapi import APIRouter, Depends

from ...deps import Services, get_services
from ...schemas.models import CoachContestReviewRequest, ContestCoachReport
from .auth import check_web_session

router = APIRouter(prefix="/coach", tags=["coach"])


@router.post("/contest-review", response_model=ContestCoachReport)
async def contest_review(
    body: CoachContestReviewRequest,
    account_id: str | None = Depends(check_web_session),
    svc: Services = Depends(get_services),
) -> ContestCoachReport:
    return await svc.coach.contest_review(
        platform_id=body.platform_id,
        handle=body.handle,
        contest_id=body.contest_id,
        account_id=account_id,
        force_regenerate=body.force_regenerate,
        reflection=body.reflection,
        task_id=body.task_id,
        plan_revision=body.plan_revision,
        cache_only=body.cache_only,
        review_progress=body.review_progress,
        completed_days=body.completed_days,
    )
