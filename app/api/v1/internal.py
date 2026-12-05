from __future__ import annotations

import hmac
from typing import Optional

from fastapi import APIRouter, Depends, Header

from ...config import get_settings
from ...core.errors import AppError, UnauthorizedError
from ...deps import Services, get_services
from ...schemas.models import CatalogSyncResponse, DispatchAlertsResponse

router = APIRouter(prefix="/internal/jobs", tags=["internal"])


def _verify_cron_secret(x_cron_secret: Optional[str] = Header(default=None, alias="X-Cron-Secret")) -> None:
    expected = get_settings().internal_cron_secret.strip()
    if not expected or not x_cron_secret:
        raise UnauthorizedError("Missing or unconfigured cron secret")
    if not hmac.compare_digest(x_cron_secret.encode("utf-8"), expected.encode("utf-8")):
        raise UnauthorizedError("Invalid cron secret")


@router.post(
    "/dispatch-alerts",
    response_model=DispatchAlertsResponse,
    dependencies=[Depends(_verify_cron_secret)],
)
async def dispatch_alerts(
    dry_run: Optional[bool] = None,
    svc: Services = Depends(get_services),
) -> DispatchAlertsResponse:
    if svc.notifications is None:
        raise AppError("Notification service is unavailable")
    return await svc.notifications.dispatch_alerts(force_dry_run=dry_run)


@router.post(
    "/sync-catalog",
    response_model=CatalogSyncResponse,
    dependencies=[Depends(_verify_cron_secret)],
)
async def sync_catalog(
    svc: Services = Depends(get_services),
) -> CatalogSyncResponse:
    if svc.catalog is None:
        raise AppError("Catalog service is unavailable")
    return await svc.catalog.sync_catalog()
