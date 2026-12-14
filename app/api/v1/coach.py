from __future__ import annotations

from fastapi import APIRouter, Depends, Request

from ...deps import Services, get_services
from ...schemas.models import CoachContestReviewRequest, ContestCoachReport

router = APIRouter(prefix="/coach", tags=["coach"])


def _client_identifier(request: Request) -> str:
    device_id = request.headers.get("x-device-id", "").strip()
    if device_id:
        return f"dev:{device_id}"
    forwarded = request.headers.get("x-forwarded-for", "").split(",")[0].strip()
    if forwarded:
        return f"ip:{forwarded}"
    host = request.client.host if request.client else "local"
    return f"ip:{host}"


@router.post("/contest-review", response_model=ContestCoachReport)
async def contest_review(
    body: CoachContestReviewRequest,
    request: Request,
    svc: Services = Depends(get_services),
) -> ContestCoachReport:
    return await svc.coach.contest_review(
        platform_id=body.platform_id,
        handle=body.handle,
        contest_id=body.contest_id,
        rate_limit_key=_client_identifier(request),
        force_regenerate=body.force_regenerate,
    )
