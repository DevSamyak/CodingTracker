from __future__ import annotations

from dataclasses import dataclass

from fastapi import Request

from .core.cache import CacheStore
from .db.session import Database
from .services.catalog_service import CatalogService
from .services.coach_service import CoachService
from .services.contest_service import ContestService
from .services.potd_service import PotdService
from .services.profile_service import ProfileService


@dataclass
class Services:
    profiles: ProfileService
    contests: ContestService
    potd: PotdService
    catalog: CatalogService
    coach: CoachService
    cache: CacheStore
    db: Database


def get_services(request: Request) -> Services:
    return request.app.state.services
