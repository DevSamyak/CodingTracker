from __future__ import annotations

from typing import List, Optional

from fastapi import APIRouter, Depends, Query, Request

from ...core.rate_limit import client_identifier
from ...deps import Services, get_services
from ...schemas.models import ContestsResponse, PotdResponse

router = APIRouter(tags=["contests"])


@router.get("/contests", response_model=ContestsResponse, summary="Upcoming and running contests")
async def list_contests(
    request: Request,
    platforms: Optional[List[str]] = Query(None, description="Repeat or comma-separate: ?platforms=codeforces,atcoder"),
    force: bool = Query(False),
    svc: Services = Depends(get_services),
):
    if force and svc.rate_limiter is not None:
        await svc.rate_limiter.enforce(
            f"force:contests:{client_identifier(request)}",
            limit=1,
            window_seconds=300,
            message="Force refresh is limited to once every 5 minutes.",
        )
    flat: Optional[List[str]] = None
    if platforms:
        flat = [p.strip() for item in platforms for p in item.split(",") if p.strip()]
    return await svc.contests.upcoming(flat, force=force)


@router.get("/potd", response_model=PotdResponse, summary="Problem of the day")
async def potd(svc: Services = Depends(get_services)):
    return await svc.potd.today()
