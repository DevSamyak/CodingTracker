from __future__ import annotations

from fastapi import APIRouter, Depends, Request

from ...core.errors import AppError
from ...core.rate_limit import client_identifier
from ...deps import Services, get_services
from ...schemas.models import CoachContestReviewRequest, ContestCoachReport

router = APIRouter(prefix="/coach", tags=["coach"])


@router.post("/contest-review", response_model=ContestCoachReport)
async def contest_review(
    body: CoachContestReviewRequest,
    request: Request,
    svc: Services = Depends(get_services),
) -> ContestCoachReport:
    if svc.coach is None:
        raise AppError("Coach service is unavailable")
    return await svc.coach.contest_review(
        platform_id=body.platform_id,
        handle=body.handle,
        contest_id=body.contest_id,
        rate_limit_key=client_identifier(request),
        force_regenerate=body.force_regenerate,
    )
