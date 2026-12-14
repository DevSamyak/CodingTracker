from __future__ import annotations

import hmac
from typing import Optional

from fastapi import APIRouter, Depends, Header

from ...config import get_settings
from ...core.errors import UnauthorizedError
from ...deps import Services, get_services
from ...schemas.models import CatalogSyncResponse

router = APIRouter(prefix="/internal/jobs", tags=["internal"])


def _verify_cron_secret(x_cron_secret: Optional[str] = Header(default=None, alias="X-Cron-Secret")) -> None:
    expected = get_settings().internal_cron_secret.strip()
    if not expected or not x_cron_secret:
        raise UnauthorizedError("Missing or unconfigured cron secret")
    if not hmac.compare_digest(x_cron_secret.encode("utf-8"), expected.encode("utf-8")):
        raise UnauthorizedError("Invalid cron secret")


@router.post(
    "/sync-catalog",
    response_model=CatalogSyncResponse,
    dependencies=[Depends(_verify_cron_secret)],
)
async def sync_catalog(
    svc: Services = Depends(get_services),
) -> CatalogSyncResponse:
    return await svc.catalog.sync_catalog()
