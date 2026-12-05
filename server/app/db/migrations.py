"""Lightweight idempotent schema bootstrapper."""

from __future__ import annotations

import logging

from sqlalchemy.ext.asyncio import AsyncEngine

from .models import Base

log = logging.getLogger(__name__)


async def bootstrap_schema(engine: AsyncEngine) -> None:
    """Create missing tables idempotently (safe on Neon Postgres and local SQLite)."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    log.debug("Database schema bootstrap complete.")
