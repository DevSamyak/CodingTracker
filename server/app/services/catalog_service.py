"""Public problem catalog synchronization for Codeforces and AtCoder."""

from __future__ import annotations

import logging
import math
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional, Protocol

from ..db.repositories import CatalogRepository, InMemoryCatalogRepository
from ..providers.base import HttpClient, utcnow
from ..schemas.models import CatalogSyncResponse, ProblemCandidate

log = logging.getLogger(__name__)

CF_PROBLEMSET_URL = "https://codeforces.com/api/problemset.problems"
ATCODER_PROBLEMS_URL = "https://kenkoooo.com/atcoder/resources/problems.json"
ATCODER_MODELS_URL = "https://kenkoooo.com/atcoder/resources/problem-models.json"


class CatalogStore(Protocol):
    async def upsert_many(self, problems: List[ProblemCandidate]) -> int: ...

    async def find_candidates(
        self,
        platform_id: str,
        *,
        min_rating: int,
        max_rating: int,
        target_tags: List[str],
        exclude_ids: set[str],
        limit: int = 5,
    ) -> List[ProblemCandidate]: ...


def _normalize_atcoder_rating(raw_diff: Any) -> Optional[int]:
    if not isinstance(raw_diff, (int, float)):
        return None
    val = float(raw_diff)
    if val >= 400:
        return int(round(val))
    return max(50, int(round(400.0 / math.exp((400.0 - val) / 400.0))))


def parse_codeforces_catalog(payload: Dict[str, Any]) -> List[ProblemCandidate]:
    if payload.get("status") != "OK":
        return []
    problems = (payload.get("result") or {}).get("problems") or []
    out: List[ProblemCandidate] = []
    for p in problems:
        cid = p.get("contestId")
        idx = p.get("index")
        name = p.get("name")
        if cid is None or not idx or not name:
            continue
        rating = p.get("rating")
        tags = [str(t) for t in (p.get("tags") or []) if t]
        out.append(
            ProblemCandidate(
                platform_id="codeforces",
                problem_id=f"{cid}{idx}",
                name=str(name),
                rating=int(rating) if isinstance(rating, (int, float)) else None,
                tags=tags,
                url=f"https://codeforces.com/problemset/problem/{cid}/{idx}",
            )
        )
    return out


def parse_atcoder_catalog(
    problems: List[Dict[str, Any]],
    models: Optional[Dict[str, Any]] = None,
) -> List[ProblemCandidate]:
    models_map = models if isinstance(models, dict) else {}
    out: List[ProblemCandidate] = []
    for p in problems:
        pid = p.get("id")
        cid = p.get("contest_id")
        title = p.get("title") or p.get("name")
        if not pid or not cid or not title:
            continue
        model = models_map.get(pid) if isinstance(models_map.get(pid), dict) else None
        rating = _normalize_atcoder_rating(model.get("difficulty")) if model else None
        out.append(
            ProblemCandidate(
                platform_id="atcoder",
                problem_id=str(pid),
                name=str(title),
                rating=rating,
                tags=[],
                url=f"https://atcoder.jp/contests/{cid}/tasks/{pid}",
            )
        )
    return out


class CatalogService:
    def __init__(
        self,
        http: HttpClient,
        repo: Optional[CatalogRepository | InMemoryCatalogRepository] = None,
        now_fn: Callable[[], datetime] = utcnow,
    ):
        self._http = http
        self._repo: CatalogRepository | InMemoryCatalogRepository = repo or InMemoryCatalogRepository()
        self._now_fn = now_fn

    @property
    def repo(self) -> CatalogRepository | InMemoryCatalogRepository:
        return self._repo

    async def sync_catalog(self) -> CatalogSyncResponse:
        warnings: List[str] = []
        cf_items: List[ProblemCandidate] = []
        ac_items: List[ProblemCandidate] = []

        try:
            cf_payload = await self._http.get_json(CF_PROBLEMSET_URL)
            cf_items = parse_codeforces_catalog(cf_payload)
        except Exception as exc:
            log.warning("Codeforces problem catalog sync failed: %r", exc)
            warnings.append(f"codeforces: {exc}")

        try:
            ac_raw = await self._http.get_json(ATCODER_PROBLEMS_URL)
            models_raw: Optional[Dict[str, Any]] = None
            try:
                models_raw = await self._http.get_json(ATCODER_MODELS_URL)
            except Exception:
                models_raw = None
            if isinstance(ac_raw, list):
                ac_items = parse_atcoder_catalog(ac_raw, models_raw)
        except Exception as exc:
            log.warning("AtCoder problem catalog sync failed: %r", exc)
            warnings.append(f"atcoder: {exc}")

        combined = cf_items + ac_items
        total_upserted = await self._repo.upsert_many(combined) if combined else 0
        return CatalogSyncResponse(
            synced_at=self._now_fn().astimezone(timezone.utc),
            codeforces_count=len(cf_items),
            atcoder_count=len(ac_items),
            total_upserted=total_upserted,
            warnings=warnings,
        )
