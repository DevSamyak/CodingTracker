from __future__ import annotations

from dataclasses import dataclass
from typing import Optional

from fastapi import Request

from .core.cache import CacheManager
from .core.rate_limit import SlidingWindowRateLimiter
from .db.session import Database
from .services.catalog_service import CatalogService
from .services.coach_service import CoachService
from .services.contest_service import ContestService
from .services.notification_service import NotificationService
from .services.potd_service import PotdService
from .services.profile_service import ProfileService


@dataclass
class Services:
    profiles: ProfileService
    contests: ContestService
    potd: PotdService
    notifications: Optional[NotificationService] = None
    catalog: Optional[CatalogService] = None
    coach: Optional[CoachService] = None
    cache: Optional[CacheManager] = None
    db: Optional[Database] = None
    rate_limiter: Optional[SlidingWindowRateLimiter] = None


def get_services(request: Request) -> Services:
    return request.app.state.services
