"""Google account creation and revocable browser sessions."""
import time
from uuid import uuid4

import jwt
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from google.auth.exceptions import GoogleAuthError
from google.auth.transport.requests import Request as GoogleRequest
from google.oauth2.id_token import verify_oauth2_token
from pydantic import BaseModel, Field, SecretStr
from requests.exceptions import RequestException
from sqlalchemy import delete, select
from sqlalchemy.exc import IntegrityError
from starlette.concurrency import run_in_threadpool

from ...config import get_settings
from ...db.models import WebAccount, WebSession
from ...deps import Services, get_services

COOKIE = "codly_session"
LIFETIME = 30 * 24 * 3600
ISSUER = "codly"
AUDIENCE = "codly-web"


def check_origin(request: Request, response: Response):
    response.headers["Cache-Control"] = "no-store"
    origin = request.headers.get("origin")
    # A reverse proxy can forward the API host instead of the browser host.
    expected = get_settings().web_origin or str(request.base_url)
    if origin and origin != expected.rstrip("/"):
        raise HTTPException(403, "Unexpected sign-in origin")
    if request.method == "POST" and request.headers.get("x-codly-web") != "1":
        raise HTTPException(403, "Invalid sign-in request")


router = APIRouter(prefix="/auth", tags=["auth"], dependencies=[Depends(check_origin)])


class GoogleLogin(BaseModel):
    idToken: SecretStr = Field(min_length=1, max_length=8192)


def verify_identity(token: str, client_id: str):
    try:
        claims = verify_oauth2_token(token, GoogleRequest(), audience=client_id)
    except ValueError as exc:
        raise HTTPException(401, "Google could not verify this sign-in.") from exc
    except (RequestException, GoogleAuthError) as exc:
        raise HTTPException(503, "Google sign-in is temporarily unavailable.") from exc
    if not claims.get("sub") or not claims.get("email") or claims.get("email_verified") is not True:
        raise HTTPException(401, "A verified Google account is required.")
    return claims


def configured():
    settings = get_settings()
    return bool(settings.google_client_id and len(settings.jwt_secret.encode()) >= 32)


def session_data(account, expires):
    return {"user": {"id": account.id, "email": account.email, "name": account.name,
                     "picture": account.picture}, "expiresAt": expires * 1000}


def decode(request: Request):
    token = request.cookies.get(COOKIE)
    if not token or not configured():
        return None
    try:
        return jwt.decode(token, get_settings().jwt_secret, algorithms=["HS256"],
                          issuer=ISSUER, audience=AUDIENCE,
                          options={"require": ["exp", "iat", "sub", "jti"]})
    except jwt.InvalidTokenError:
        return None


@router.get("/config")
async def config(request: Request):
    if not configured():
        return {"clientId": None, "hasSession": False, "reason": "not_configured"}
    if not getattr(request.app.state, "account_storage_available", True):
        return {"clientId": None, "hasSession": False, "reason": "storage_unavailable"}
    # A valid signature only signals whether to request /me, which checks revocation.
    return {"clientId": get_settings().google_client_id, "hasSession": decode(request) is not None}


@router.post("/google")
async def sign_in(body: GoogleLogin, request: Request, response: Response,
                  services: Services = Depends(get_services)):
    settings = get_settings()
    if not configured() or services.db is None or not getattr(request.app.state, "account_storage_available", True):
        raise HTTPException(503, "Sign-in is temporarily unavailable.")
    claims = await run_in_threadpool(verify_identity, body.idToken.get_secret_value(), settings.google_client_id)
    now = int(time.time())
    expires = now + LIFETIME
    sid = str(uuid4())
    previous = decode(request)
    async with services.db.session() as db:
        lookup = select(WebAccount).where(WebAccount.google_sub == claims["sub"])
        account = await db.scalar(lookup)
        email = claims["email"]
        if account is None:
            account = WebAccount(id=str(uuid4()), google_sub=claims["sub"], email=email, name=email)
            db.add(account)
            try:
                await db.flush()
            except IntegrityError:
                # Two tabs can complete the first sign-in at the same time.
                await db.rollback()
                account = (await db.scalars(lookup)).one()
        account.email = email
        account.name = claims.get("name") or email
        account.picture = claims.get("picture")
        await db.execute(delete(WebSession).where(WebSession.expires_at <= now))
        if previous:
            await db.execute(delete(WebSession).where(WebSession.id == previous["jti"]))
        db.add(WebSession(id=sid, account_id=account.id, expires_at=expires))
        await db.commit()
    token = jwt.encode({"iss": ISSUER, "aud": AUDIENCE, "sub": account.id,
                        "iat": now, "exp": expires, "jti": sid}, settings.jwt_secret, algorithm="HS256")
    local = request.url.hostname in {"localhost", "127.0.0.1", "::1"} and request.url.scheme == "http"
    response.set_cookie(COOKIE, token, httponly=True, secure=not local, max_age=LIFETIME,
                        samesite="lax", path="/api/v1")
    return session_data(account, expires)


@router.get("/me")
async def current_user(request: Request, services: Services = Depends(get_services)):
    claims = decode(request)
    if not claims or services.db is None:
        raise HTTPException(401, "Sign in to continue.")
    async with services.db.session() as db:
        account = await db.scalar(select(WebAccount).join(WebSession).where(
            WebSession.id == claims["jti"], WebAccount.id == claims["sub"],
            WebSession.expires_at > int(time.time())))
    if account is None:
        raise HTTPException(401, "Session expired.")
    return session_data(account, claims["exp"])


@router.post("/logout")
async def sign_out(request: Request, response: Response, services: Services = Depends(get_services)):
    claims = decode(request)
    if claims and services.db is not None:
        async with services.db.session() as db:
            await db.execute(delete(WebSession).where(WebSession.id == claims["jti"]))
            await db.commit()
    response.delete_cookie(COOKIE, path="/api/v1", httponly=True, samesite="lax")
    return {"signedOut": True}


async def check_web_session(request: Request, response: Response,
                            services: Services = Depends(get_services)) -> str | None:
    """Only a validated session can supply an account ID. Public clients get none."""
    if "x-codly-web" not in request.headers and COOKIE not in request.cookies:
        return None
    if request.method == "POST":
        check_origin(request, response)
    session = await current_user(request, services)
    return session["user"]["id"]
