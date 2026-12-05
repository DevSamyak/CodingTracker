from fastapi import APIRouter

from . import coach, contests, notifications, profiles

api_router = APIRouter(prefix="/api/v1")
api_router.include_router(profiles.router)
api_router.include_router(contests.router)
api_router.include_router(notifications.router)
api_router.include_router(coach.router)
