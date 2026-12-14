from fastapi import APIRouter, Depends

from . import auth, coach, contests, profiles

api_router = APIRouter(prefix="/api/v1")
web_session = [Depends(auth.check_web_session)]
api_router.include_router(profiles.router, dependencies=web_session)
api_router.include_router(contests.router, dependencies=web_session)
api_router.include_router(coach.router, dependencies=web_session)

api_router.include_router(auth.router)
