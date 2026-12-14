from __future__ import annotations

from typing import Dict

from ..core.http import HttpClient
from ..providers.atcoder import AtCoderProvider
from ..providers.base import PlatformProvider
from ..providers.codechef import CodeChefProvider
from ..providers.codeforces import CodeforcesProvider
from ..providers.leetcode import LeetCodeProvider

# Platforms that publish contest schedules.
CONTEST_PLATFORMS = ("codeforces", "leetcode", "codechef", "atcoder")


def build_providers(http: HttpClient) -> Dict[str, PlatformProvider]:
    providers = [
        CodeforcesProvider(http),
        LeetCodeProvider(http),
        CodeChefProvider(http),
        AtCoderProvider(http),
    ]
    return {p.platform_id: p for p in providers}
