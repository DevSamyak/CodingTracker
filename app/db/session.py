"""Async SQLAlchemy engine and session management with asyncpg + aiosqlite fallback."""

from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager, nullcontext
from typing import AsyncIterator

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
        kwargs: dict = {"echo": echo, "future": True}
        if not self.is_sqlite:
            kwargs["pool_pre_ping"] = True
            kwargs["pool_size"] = 5
            kwargs["max_overflow"] = 5
        # In-memory SQLite shares one connection across all sessions.
        self._guard = asyncio.Lock() if self.is_sqlite and url.endswith(":memory:") else nullcontext()
        self.engine: AsyncEngine = create_async_engine(url, **kwargs)
        self.session_factory: async_sessionmaker[AsyncSession] = async_sessionmaker(
            self.engine,
            expire_on_commit=False,
            class_=AsyncSession,
        )

    @asynccontextmanager
    async def session(self) -> AsyncIterator[AsyncSession]:
        async with self._guard, self.session_factory() as sess:
            yield sess

    async def dispose(self) -> None:
        await self.engine.dispose()
