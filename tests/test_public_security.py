import ssl
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

import pytest
from fastapi.testclient import TestClient

from app import main
from app.api.v1 import auth
from app.schemas.models import ContestAutopsyMetrics, ContestCoachReport
from app.core.errors import RateLimitError
from app.db import Database, bootstrap_schema
from app.deps import get_services
from app.services.coach_service import CoachService


@pytest.fixture
def api(monkeypatch):
    monkeypatch.setattr(main, "_request_counts", {})
    monkeypatch.setitem(main.app.dependency_overrides, get_services, lambda: SimpleNamespace(db=None))
    return TestClient(main.app, base_url="https://testserver")


def test_web_requests_require_session_and_no_store(api):
    reply = api.post("/api/v1/coach/contest-review", headers={"X-Codly-Web": "1"},
                     json={"platformId": "codeforces", "handle": "alice", "contestId": "15"})
    assert reply.status_code == 401
    assert "no-store" in reply.headers["cache-control"]
    assert api.get("/api/v1/auth/me").status_code == 401
    preflight = api.options("/api/v1/auth/google", headers={
        "Origin": "https://unrelated.example.org", "Access-Control-Request-Method": "POST",
    })
    assert "access-control-allow-origin" not in preflight.headers


def test_login_throttled_and_validation_redacted(api):
    with patch("app.main.time", monotonic=lambda: 120):
        for _ in range(15):
            reply = api.post("/api/v1/auth/google", headers={"X-Codly-Web": "1"},
                             json={"idToken": {"invalid": "private-test-value"}})
            assert reply.status_code == 422
            assert "private-test-value" not in reply.text
        assert api.post("/api/v1/auth/google").status_code == 429
        assert api.get("/api/v1/auth/me").status_code == 401


@pytest.mark.asyncio
async def test_shared_daily_budget_and_rollback():
    db = Database("sqlite+aiosqlite:///:memory:")
    try:
        await bootstrap_schema(db.engine)
        coach = CoachService(analytics=None, db=db, daily_ai_limit=1)
        await coach._reserve_review("first")
        with pytest.raises(RateLimitError):
            await coach._reserve_review("second")
        coach = CoachService(analytics=None, db=db, daily_ai_limit=10)
        for _ in range(5):
            await coach._reserve_review("second")
        with pytest.raises(RateLimitError):
            await coach._reserve_review("second")
    finally:
        await db.dispose()


def test_remote_postgres_requires_a_verified_certificate(monkeypatch, tmp_path):
    monkeypatch.setenv("SSL_CERT_FILE", str(tmp_path / "missing.pem"))
    monkeypatch.setenv("SSL_CERT_DIR", str(tmp_path))
    with patch("app.db.session.create_async_engine") as engine:
        Database("postgresql+asyncpg://db.example.org/codly?sslmode=require")
        context = engine.call_args.kwargs["connect_args"]["ssl"]
        assert context.cert_store_stats()["x509_ca"] > 0
        assert context.check_hostname and context.verify_mode == ssl.CERT_REQUIRED
        assert engine.call_args.kwargs["hide_parameters"]

def test_coach_identity_comes_only_from_verified_session(api, monkeypatch):
    payload = {"platformId": "codeforces", "handle": "alice", "contestId": "15"}
    metrics = ContestAutopsyMetrics(platform_id="codeforces", handle="alice", contest_id="15", contest_name="Test")
    report = ContestCoachReport(**payload, headline="Test", rank_cost_analysis="Test", metrics=metrics)
    coach = AsyncMock()
    coach.contest_review.return_value = report
    monkeypatch.setitem(main.app.dependency_overrides, get_services, lambda: SimpleNamespace(coach=coach))
    url = "/api/v1/coach/contest-review"
    assert api.post(url, json=payload).is_success
    assert coach.contest_review.call_args.kwargs["account_id"] is None
    with patch.object(auth, "current_user", AsyncMock(return_value={"user": {"id": "verified"}})):
        assert api.post(url, headers={"X-Codly-Web": "1"}, json=payload).is_success
        assert coach.contest_review.call_args.kwargs["account_id"] == "verified"
        refused = api.post(url, headers={"X-Codly-Web": "1", "Origin": "https://unrelated.example.org"}, json=payload)
        assert refused.status_code == 403
        assert coach.contest_review.call_count == 2


@pytest.mark.parametrize("host,expected", [
    ("db.example.supabase.co", True),
    ("aws-0-ap-south-1.pooler.supabase.com", True),
    ("db.example.supabase.co.example.org", False),
    ("db.example.org", False),
])
def test_supabase_ca_scope(host, expected):
    with patch("app.db.session.create_async_engine") as engine:
        Database(f"postgresql+asyncpg://{host}/postgres?sslmode=require")
        context = engine.call_args.kwargs["connect_args"]["ssl"]
        assert context.check_hostname and context.verify_mode == ssl.CERT_REQUIRED
        assert any(
            ("commonName", "Supabase Root 2021 CA") in field
            for cert in context.get_ca_certs()
            for field in cert["subject"]
        ) is expected
