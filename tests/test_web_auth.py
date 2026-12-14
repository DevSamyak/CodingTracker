import secrets
from types import SimpleNamespace
from unittest.mock import patch

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.api.v1 import auth
from app.db import Database, bootstrap_schema
from app.deps import get_services


@pytest.fixture
def web(tmp_path):
    from contextlib import asynccontextmanager

    @asynccontextmanager
    async def lifespan(app):
        db = Database(f"sqlite+aiosqlite:///{tmp_path}/accounts.db")
        await bootstrap_schema(db.engine)
        app.dependency_overrides[get_services] = lambda: SimpleNamespace(db=db)
        yield
        await db.dispose()

    app = FastAPI(lifespan=lifespan)
    app.include_router(auth.router, prefix="/api/v1")
    settings = SimpleNamespace(web_origin="", google_client_id="test-client", jwt_secret=secrets.token_urlsafe(48))
    with patch.object(auth, "get_settings", return_value=settings), patch.object(auth, "verify_oauth2_token") as verify:
        verify.return_value = {"sub": "first", "email": "alice@example.org", "email_verified": True}
        with TestClient(app, base_url="https://testserver", headers={"X-Codly-Web": "1"}) as client:
            yield client, verify, settings


def login(client):
    return client.post("/api/v1/auth/google", json={"idToken": "test-assertion"})


def test_sign_up_restore_logout_return_and_account_isolation(web):
    client, verify, _ = web
    assert client.get("/api/v1/auth/me").status_code == 401
    response = login(client)
    assert response.status_code == 200
    assert verify.call_args.kwargs["audience"] == "test-client"
    header = response.headers["set-cookie"].lower()
    assert all(flag in header for flag in ["httponly", "secure", "samesite=lax", "max-age=2592000"])
    assert "accessToken" not in response.json()
    account_id = response.json()["user"]["id"]
    assert client.get("/api/v1/auth/me").json() == response.json()
    previous = client.cookies[auth.COOKIE]
    assert client.post("/api/v1/auth/logout").is_success
    assert auth.COOKIE not in client.cookies
    replay = client.get("/api/v1/auth/me", headers={"cookie": f"{auth.COOKIE}={previous}"})
    assert replay.status_code == 401
    verify.return_value["email"] = "changed@example.org"
    assert login(client).json()["user"]["id"] == account_id
    verify.return_value["sub"] = "second"
    assert login(client).json()["user"]["id"] != account_id


def test_invalid_credentials_and_origins(web):
    client, verify, settings = web
    verify.return_value["email_verified"] = False
    assert login(client).status_code == 401
    verify.side_effect = ValueError("invalid signature")
    assert login(client).status_code == 401
    assert auth.COOKIE not in client.cookies
    assert client.post("/api/v1/auth/logout", headers={"Origin": "https://other.example.org"}).status_code == 403
    settings.jwt_secret = ""
    assert login(client).status_code == 503
    assert client.get("/api/v1/auth/config").json()["clientId"] is None


def test_expired_and_forged_sessions(web):
    client, _, _ = web
    with patch.object(auth, "LIFETIME", -1):
        expired = login(client).headers["set-cookie"].split(";", 1)[0]
    assert client.get("/api/v1/auth/me", headers={"cookie": expired}).status_code == 401
    assert client.get("/api/v1/auth/me").status_code == 401
    assert login(client).is_success
    client.cookies.clear()
    client.cookies.set(auth.COOKIE, "invalid")
    assert client.get("/api/v1/auth/me").status_code == 401


def test_proxied_web_origin(web):
    client, _, settings = web
    settings.web_origin = "https://codly.example.org/"
    client.headers["Origin"] = "https://codly.example.org"
    assert login(client).status_code == 200
    assert client.get("/api/v1/auth/me").is_success
    client.headers["Origin"] = "https://unrelated.example.org"
    assert login(client).status_code == 403
    assert client.post("/api/v1/auth/logout").status_code == 403
    client.headers["Origin"] = "https://codly.example.org"
    assert client.post("/api/v1/auth/logout").is_success


def test_session_hint_and_unavailable_storage(web):
    client, _, settings = web
    url = "/api/v1/auth/config"
    response = client.get(url)
    assert response.headers["cache-control"] == "no-store"
    assert response.json() == {"clientId": settings.google_client_id, "hasSession": False}
    assert client.get("/api/v1/auth/me").status_code == 401
    assert login(client).is_success
    assert client.get(url).json()["hasSession"] is True
    client.cookies.clear()
    client.cookies.set(auth.COOKIE, "invalid")
    assert client.get(url).json()["hasSession"] is False
    client.app.state.account_storage_available = False
    assert client.get(url).json() == {
        "clientId": None, "hasSession": False, "reason": "storage_unavailable"
    }
    assert login(client).status_code == 503
    settings.jwt_secret = ""
    assert client.get(url).json()["reason"] == "not_configured"


@pytest.mark.asyncio
async def test_startup_recovers_from_transient_postgres_failure():
    from unittest.mock import AsyncMock, MagicMock
    from app import main

    db = MagicMock(is_sqlite=False, dispose=AsyncMock())
    bootstrap = AsyncMock(side_effect=[TimeoutError(), None])
    app = FastAPI()
    with patch.object(main, "Database", return_value=db), \
         patch.object(main, "bootstrap_schema", bootstrap), \
         patch.object(main.asyncio, "sleep", AsyncMock()):
        async with main.lifespan(app):
            assert app.state.account_storage_available
            assert app.state.services.db is db
            assert bootstrap.await_count == 2
