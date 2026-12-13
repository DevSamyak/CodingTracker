from __future__ import annotations

import logging

from ..core.cache import CacheManager
from ..providers.leetcode import LeetCodeProvider
from ..schemas.models import Potd, PotdResponse

log = logging.getLogger(__name__)


class PotdService:
    def __init__(self, leetcode: LeetCodeProvider, cache: CacheManager, ttl: float = 3600):
        self._lc = leetcode
        self._cache = cache
        self._ttl = ttl

    async def today(self) -> PotdResponse:
        try:
            cached = await self._cache.get("potd:leetcode")
            if cached is None:
                leetcode = await self._lc.potd()
                if leetcode:
                    await self._cache.set("potd:leetcode", leetcode.model_dump(mode="json"), self._ttl)
            else:
                leetcode = Potd.model_validate(cached)
        except Exception as exc:  # POTD is decoration; never fail the request
            log.warning("LeetCode POTD failed: %r", exc)
            leetcode = None
        return PotdResponse(leetcode=leetcode)
