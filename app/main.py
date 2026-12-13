from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.exception_handlers import request_validation_exception_handler
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from .api.v1 import internal
from .api.v1.router import api_router
from .config import get_settings
from .core.cache import CacheManager, UpstashRedisClient
from .core.errors import AppError, BadRequestError
from .core.httpx_client import HttpxClient
from .core.rate_limit import RedisRateLimiter
from .db import (
    AIReportRepository,
    CatalogRepository,
    ContestCacheRepository,
    Database,
    NotificationRepository,
    bootstrap_schema,
    normalize_database_url,
)
from .deps import Services
from .services.analytics_service import AnalyticsService
from .services.catalog_service import CatalogService
from .services.coach_service import CoachService, build_coach_llm
from .services.contest_service import ContestService
from .services.notification_service import FirebasePushSender, NotificationService
from .services.potd_service import PotdService
from .services.profile_service import ProfileService
from .services.registry import build_providers

log = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI):
    s = get_settings()

    redis_client = (
        UpstashRedisClient(s.upstash_redis_rest_url, s.upstash_redis_rest_token)
        if s.upstash_redis_rest_url and s.upstash_redis_rest_token
        else None
    )
    cache = CacheManager(redis_client)
    rate_limiter = RedisRateLimiter(redis=redis_client)

    db_url = normalize_database_url(s.database_url, s.local_sqlite_url)
    db: Database | None = None
    try:
        db = Database(db_url)
        await bootstrap_schema(db.engine)
    except Exception:
        log.warning("Database initialization failed, using temporary SQLite storage")
        if db is not None:
            await db.dispose()
        db = Database("sqlite+aiosqlite:///:memory:")
        await bootstrap_schema(db.engine)
    contest_repo = ContestCacheRepository(db)

    http = HttpxClient(timeout=s.http_timeout_seconds)
    providers = build_providers(http)

    profiles_svc = ProfileService(
        providers,
        cache,
        profile_ttl=float(s.profile_soft_ttl_seconds),
        history_ttl=float(s.history_ttl_seconds),
        db=db,
        profile_hard_ttl=float(s.profile_hard_ttl_seconds),
    )
    contests_svc = ContestService(
        providers,
        cache,
        ttl=float(s.contests_soft_ttl_seconds),
        near_soft_ttl=float(s.contests_near_soft_ttl_seconds),
        repo=contest_repo,
    )
    notif_repo = NotificationRepository(db)
    notif_sender = FirebasePushSender(s.firebase_credentials_json)
    notifications_svc = NotificationService(
        contests=contests_svc,
        profiles=profiles_svc,
        cache=cache,
        repo=notif_repo,
        contest_repo=contest_repo,
        sender=notif_sender,
    )
    catalog_repo = CatalogRepository(db)
    catalog_svc = CatalogService(http=http, repo=catalog_repo)
    analytics_svc = AnalyticsService(http=http, profiles=profiles_svc, catalog_repo=catalog_repo)
    report_repo = AIReportRepository(db)
    coach_llm = build_coach_llm(
        gemini_api_key=s.gemini_api_key,
        groq_api_key=s.groq_api_key,
        timeout_seconds=s.http_timeout_seconds,
    )
    coach_svc = CoachService(
        analytics=analytics_svc,
        report_repo=report_repo,
        llm=coach_llm,
        rate_limiter=rate_limiter,
    )

    app.state.services = Services(
        profiles=profiles_svc,
        contests=contests_svc,
        potd=PotdService(providers["leetcode"], cache, s.potd_ttl_seconds),  # type: ignore[arg-type]
        notifications=notifications_svc,
        catalog=catalog_svc,
        coach=coach_svc,
        cache=cache,
        db=db,
        rate_limiter=rate_limiter,
    )
    try:
        yield
    finally:
        await cache.aclose()
        await http.aclose()
        if db is not None:
            await db.dispose()


app = FastAPI(
    title="CpTracker API",
    version="1.0.0",
    description="Aggregates Codeforces, LeetCode, CodeChef and AtCoder data for the Krono Flutter app.",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=get_settings().cors_origins,
    allow_methods=["GET", "POST", "PATCH"],
    allow_headers=["*"],
)


@app.exception_handler(RequestValidationError)
async def validation_error(request: Request, exc: RequestValidationError):
    for error in exc.errors():
        if error["type"] == "literal_error" and error["loc"][-1] in ("platform", "platformId", "platform_id"):
            return await app_error_handler(request, BadRequestError(f"Unsupported platform: {error['input']}"))
    return await request_validation_exception_handler(request, exc)


@app.exception_handler(AppError)
async def app_error_handler(_: Request, exc: AppError) -> JSONResponse:
    return JSONResponse(status_code=exc.status_code, content={"error": {"code": exc.code, "message": exc.message}})


@app.get("/health", tags=["meta"])
async def health(request: Request) -> dict:
    svc: Services | None = getattr(request.app.state, "services", None)
    return {
        "status": "ok",
        "redis": bool(svc and svc.cache and svc.cache.redis),
        "database": bool(svc and svc.db is not None),
    }


app.include_router(api_router)
app.include_router(internal.router)
