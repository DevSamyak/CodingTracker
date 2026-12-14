from __future__ import annotations

import logging
from typing import Optional

from ..core.cache import CacheStore
from ..providers.leetcode import LeetCodeProvider
from ..schemas.models import Potd, PotdResponse

log = logging.getLogger(__name__)


def _serialize_potd(p: Optional[Potd]) -> Optional[dict]:
    return p.model_dump(mode="json") if p is not None else None


def _deserialize_potd(raw: Optional[dict]) -> Optional[Potd]:
    return Potd.model_validate(raw) if raw is not None else None


class PotdService:
    def __init__(self, leetcode: LeetCodeProvider, cache: CacheStore, ttl: float = 3600):
        self._lc = leetcode
        self._cache = cache
        self._ttl = ttl

    async def today(self) -> PotdResponse:
        try:
            res = await self._cache.get_or_fetch(
                "potd:leetcode",
                self._ttl,
                self._lc.potd,
                serialize=_serialize_potd,
                deserialize=_deserialize_potd,
            )
            leetcode = res.value
        except Exception as exc:  # POTD is decoration; never fail the request
            log.warning("LeetCode POTD failed: %r", exc)
            leetcode = None
        return PotdResponse(leetcode=leetcode)
