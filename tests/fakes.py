"""A scriptable HttpClient for tests: no network, no httpx."""

from __future__ import annotations

from typing import Any, Callable, List, Optional, Tuple

Handler = Callable[[str, str, Optional[dict], Any], Any]


class FakeHttp:
    """handler(method, url, params, json) returns the payload or raises."""

    def __init__(self, handler: Handler):
        self.handler = handler
        self.calls: List[Tuple[str, str]] = []

    async def get_json(self, url, *, params=None, headers=None):
        self.calls.append(("GET", url))
        return self.handler("GET", url, params, None)

    async def get_text(self, url, *, params=None, headers=None):
        self.calls.append(("GET", url))
        return self.handler("GET", url, params, None)

    async def post_json(self, url, *, json, headers=None):
        self.calls.append(("POST", url))
        return self.handler("POST", url, None, json)


class FakeRedisBackend:
    def __init__(self):
        self.store: dict[str, str] = {}
        self.gets = 0
        self.sets = 0

    async def get(self, key: str) -> str | None:
        self.gets += 1
        return self.store.get(key)

    async def set(self, key: str, value: str, ex_seconds: int) -> None:
        self.ttl = ex_seconds
        self.sets += 1
        self.store[key] = value

    async def delete(self, key: str) -> None:
        self.store.pop(key, None)

    async def aclose(self) -> None:
        pass
