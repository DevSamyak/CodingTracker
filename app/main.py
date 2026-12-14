from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles

from .api.v1 import internal
from .api.v1.router import api_router
from .config import get_settings
from .core.cache import CacheStore
from .core.errors import AppError
from .core.httpx_client import HttpxClient
from .db import Database, bootstrap_schema, normalize_database_url
from .deps import Services
from .services.analytics_service import AnalyticsService
from .services.catalog_service import CatalogService
from .services.coach_service import CoachService, build_coach_llm
from .services.contest_service import ContestService
from .services.potd_service import PotdService
from .services.profile_service import ProfileService
from .services.registry import build_providers

log = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI):
    s = get_settings()

    db_url = normalize_database_url(s.database_url, s.local_sqlite_url)
    sqlite_url = normalize_database_url("", s.local_sqlite_url)
    app.state.account_storage_available = True
    db: Database | None = None
    try:
        db = Database(db_url)
        await bootstrap_schema(db.engine)
    except Exception:
        if db is not None:
            await db.dispose()
        if db_url == sqlite_url:
            raise
        app.state.account_storage_available = False
        log.warning("Database unavailable. falling back to local SQLite with web sign-in disabled.")
        db = Database(sqlite_url)
        try:
            await bootstrap_schema(db.engine)
        except Exception:
            await db.dispose()
            raise

    cache = CacheStore(db=db)
    http = HttpxClient(timeout=s.http_timeout_seconds)
    providers = build_providers(http)

    profiles_svc = ProfileService(
        providers,
        cache,
        profile_ttl=float(s.profile_ttl_seconds),
        history_ttl=float(s.history_ttl_seconds),
    )
    contests_svc = ContestService(
        providers,
        cache,
        ttl=float(s.contests_ttl_seconds),
    )
    catalog_svc = CatalogService(http=http, db=db)
    analytics_svc = AnalyticsService(http=http, profiles=profiles_svc, db=db)
    coach_llm = build_coach_llm(
        gemini_api_key=s.gemini_api_key,
        groq_api_key=s.groq_api_key,
        timeout_seconds=s.http_timeout_seconds,
    )
    coach_svc = CoachService(
        analytics=analytics_svc,
        db=db,
        llm=coach_llm,
    )

    app.state.services = Services(
        profiles=profiles_svc,
        contests=contests_svc,
        potd=PotdService(providers["leetcode"], cache, s.potd_ttl_seconds),  # type: ignore[arg-type]
        catalog=catalog_svc,
        coach=coach_svc,
        cache=cache,
        db=db,
    )
    try:
        yield
    finally:
        await http.aclose()
        await db.dispose()


app = FastAPI(
    title="CpTracker API",
    version="0.1.0",
    description="Aggregates Codeforces, LeetCode, CodeChef and AtCoder data for the Krono Flutter app.",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=get_settings().cors_origins,
    allow_methods=["GET", "POST", "PATCH"],
    allow_headers=["*"],
)


@app.exception_handler(AppError)
async def app_error_handler(_: Request, exc: AppError) -> JSONResponse:
    return JSONResponse(status_code=exc.status_code, content={"error": {"code": exc.code, "message": exc.message}})


@app.get("/health", tags=["meta"])
async def health(request: Request) -> dict:
    svc: Services | None = getattr(request.app.state, "services", None)
    return {
        "status": "ok",
        "database": bool(svc and svc.db),
    }


app.include_router(api_router)
app.include_router(internal.router)


# Serving the static web client here keeps session cookies on the same origin.
if get_settings().web_dir:
    from pathlib import Path
    web_root = Path(get_settings().web_dir).resolve()
    if not (web_root / "assets/codly.svg").is_file() or not (web_root / "index.html").is_file():
        raise RuntimeError("CPT_WEB_DIR must point to the Codly web client")
    for folder in ("assets", "css", "js"):
        app.mount(f"/{folder}", StaticFiles(directory=web_root / folder), name=folder)

    @app.get("/", include_in_schema=False)
    @app.get("/index.html", include_in_schema=False)
    async def web_home():
        return FileResponse(web_root / "index.html", headers={"Cache-Control": "no-cache"})
