"""Async SQLAlchemy engine and session management with asyncpg + aiosqlite fallback."""

from __future__ import annotations

import asyncio
import ssl
from contextlib import asynccontextmanager
from pathlib import Path
from typing import AsyncIterator, Optional

import certifi
from sqlalchemy.engine import make_url
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)


def normalize_database_url(raw_url: str, fallback_sqlite_url: str = "sqlite+aiosqlite:///./cptracker_local.db") -> str:
    url = (raw_url or "").strip()
    if not url:
        return fallback_sqlite_url
    if url.startswith("postgres://"):
        return "postgresql+asyncpg://" + url[len("postgres://"):]
    if url.startswith("postgresql://") and "+asyncpg" not in url:
        return "postgresql+asyncpg://" + url[len("postgresql://"):]
    return url


class Database:
    def __init__(self, url: str, *, echo: bool = False):
        self.url = url
        self.is_sqlite = url.startswith("sqlite")
        kwargs: dict = {"echo": echo, "future": True, "hide_parameters": True}
        if not self.is_sqlite:
            address = make_url(url)
            if address.host and address.host not in {"localhost", "127.0.0.1", "::1"}:
                # asyncpg takes an SSL context rather than libpq connection flags.
                url = address.difference_update_query(["ssl", "sslmode", "sslrootcert", "channel_binding"])
                # Supply public roots even when the container lacks a usable OS trust store.
                context = ssl.create_default_context(cafile=certifi.where())
                # Supabase signs database and pooler certificates with its own CA.
                # https://supabase.com/docs/guides/platform/ssl-enforcement
                host = address.host.lower()
                if host.endswith(".pooler.supabase.com") or (
                    host.startswith("db.") and host.endswith(".supabase.co")
                ):
                    context.load_verify_locations(cafile=str(Path(__file__).with_name("prod-ca-2021.crt")))
                kwargs["connect_args"] = {"ssl": context}
            kwargs["pool_pre_ping"] = True
            kwargs["pool_size"] = 5
            kwargs["max_overflow"] = 5
        self.engine: AsyncEngine = create_async_engine(url, **kwargs)
        self.session_factory: async_sessionmaker[AsyncSession] = async_sessionmaker(
            self.engine,
            expire_on_commit=False,
            class_=AsyncSession,
        )
        # SQLite :memory: shares one connection and file SQLite allows one writer at a time.
        self._sqlite_lock: Optional[asyncio.Lock] = asyncio.Lock() if self.is_sqlite else None

    @asynccontextmanager
    async def session(self) -> AsyncIterator[AsyncSession]:
        if self._sqlite_lock is not None:
            async with self._sqlite_lock:
                async with self.session_factory() as sess:
                    try:
                        yield sess
                    except Exception:
                        await sess.rollback()
                        raise
            return
        async with self.session_factory() as sess:
            try:
                yield sess
            except Exception:
                await sess.rollback()
                raise

    async def dispose(self) -> None:
        await self.engine.dispose()
