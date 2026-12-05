from __future__ import annotations

from fastapi import APIRouter, Depends, Query, Request

from ...core.rate_limit import client_identifier
from ...deps import Services, get_services
from ...schemas.models import (
    ActivityResponse,
    BatchRequest,
    BatchResponse,
    ContestHistoryResponse,
    PlatformId,
    RatingHistoryResponse,
    UnifiedProfile,
)

router = APIRouter(prefix="/profiles", tags=["profiles"])


@router.post("/batch", response_model=BatchResponse, summary="Refresh many profiles at once")
async def batch_profiles(
    request: Request,
    body: BatchRequest,
    force: bool = Query(False),
    svc: Services = Depends(get_services),
):
    if force and svc.rate_limiter is not None:
        await svc.rate_limiter.enforce(
            f"force:profiles:{client_identifier(request)}",
            limit=1,
            window_seconds=300,
            message="Force refresh is limited to once every 5 minutes.",
        )
    return await svc.profiles.batch_response(body.items, force=force)


@router.get("/{platform}/{handle}", response_model=UnifiedProfile)
async def get_profile(
    request: Request,
    platform: PlatformId,
    handle: str,
    force: bool = Query(False),
    svc: Services = Depends(get_services),
):
    if force and svc.rate_limiter is not None:
        await svc.rate_limiter.enforce(
            f"force:profile:{platform}:{handle.lower()}:{client_identifier(request)}",
            limit=1,
            window_seconds=300,
            message="Force refresh is limited to once every 5 minutes.",
        )
    return await svc.profiles.profile(platform, handle, force=force)


@router.get("/{platform}/{handle}/rating-history", response_model=RatingHistoryResponse)
async def rating_history(platform: PlatformId, handle: str, svc: Services = Depends(get_services)):
    points = await svc.profiles.rating_history(platform, handle)
    return RatingHistoryResponse(platform_id=platform, handle=handle, points=points)


@router.get("/{platform}/{handle}/contest-history", response_model=ContestHistoryResponse)
async def contest_history(
    platform: PlatformId,
    handle: str,
    limit: int = Query(20, ge=1, le=100),
    svc: Services = Depends(get_services),
):
    entries = await svc.profiles.contest_history(platform, handle, limit)
    return ContestHistoryResponse(platform_id=platform, handle=handle, entries=entries)


@router.get("/{platform}/{handle}/activity", response_model=ActivityResponse)
async def activity(
    platform: PlatformId,
    handle: str,
    tz_offset_minutes: int = Query(0, alias="tzOffsetMinutes", ge=-840, le=840),
    limit: int = Query(500, ge=1, le=10000),
    svc: Services = Depends(get_services),
):
    days = await svc.profiles.activity(platform, handle, tz_offset_minutes, limit)
    return ActivityResponse(platform_id=platform, handle=handle, days=days, total=sum(days.values()))
