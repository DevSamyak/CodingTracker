from __future__ import annotations

from fastapi import APIRouter, Depends

from ...core.errors import AppError
from ...deps import Services, get_services
from ...schemas.models import (
    DevicePreferencesPatchRequest,
    DevicePreferencesResponse,
    DeviceRegistrationRequest,
)

router = APIRouter(prefix="/notifications", tags=["notifications"])


@router.post("/register-device", response_model=DevicePreferencesResponse)
async def register_device(
    body: DeviceRegistrationRequest,
    svc: Services = Depends(get_services),
) -> DevicePreferencesResponse:
    if svc.notifications is None:
        raise AppError("Notification service is unavailable")
    return await svc.notifications.register_device(body)


@router.patch("/preferences", response_model=DevicePreferencesResponse)
async def update_preferences(
    body: DevicePreferencesPatchRequest,
    svc: Services = Depends(get_services),
) -> DevicePreferencesResponse:
    if svc.notifications is None:
        raise AppError("Notification service is unavailable")
    return await svc.notifications.patch_preferences(body)
