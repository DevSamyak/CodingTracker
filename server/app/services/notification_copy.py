"""Curated multi-tone copy engine for competitive programming smart alerts."""

from __future__ import annotations

import hashlib
from dataclasses import dataclass
from typing import Dict, List, Optional

from ..schemas.models import NotificationEventType, NotificationTone

PLATFORM_LABELS: Dict[str, str] = {
    "codeforces": "Codeforces",
    "leetcode": "LeetCode",
    "codechef": "CodeChef",
    "atcoder": "AtCoder",
    "geeksforgeeks": "GeeksforGeeks",
    "topcoder": "TopCoder",
    "hackerrank": "HackerRank",
}


@dataclass(frozen=True)
class CopyTemplate:
    title: str
    body: str


COPY_BANK: Dict[NotificationEventType, Dict[NotificationTone, List[CopyTemplate]]] = {
    "contest_24h": {
        "spicy": [
            CopyTemplate(
                title="{platform} drops tomorrow: {contest_name}",
                body="24h warning, chef. Hydrate, stretch those fingers, and stop ignoring DP.",
            ),
            CopyTemplate(
                title="Pre-heat your IDE — {contest_name} in 24h",
                body="Tomorrow's {platform} menu: fresh AC, mild WA tears, and zero excuses.",
            ),
        ],
        "professional": [
            CopyTemplate(
                title="Upcoming {platform} Contest (24h)",
                body="{contest_name} starts in approximately 24 hours. Review your template and setup.",
            ),
            CopyTemplate(
                title="24-Hour Reminder: {contest_name}",
                body="{platform} round begins tomorrow. Plan your schedule to compete.",
            ),
        ],
    },
    "contest_1h_register": {
        "spicy": [
            CopyTemplate(
                title="Register BEFORE the portal ghosts you!",
                body="{contest_name} starts in ~1 hour on {platform}. Lock your seat now.",
            ),
            CopyTemplate(
                title="60 mins to {contest_name} — did you hit Register?",
                body="Don't be that person begging for virtual-contest copium at T-0.",
            ),
        ],
        "professional": [
            CopyTemplate(
                title="Registration Closing Soon: {contest_name}",
                body="{platform} contest starts in 1 hour. Confirm your registration before the deadline.",
            ),
            CopyTemplate(
                title="1-Hour Reminder: {contest_name}",
                body="{contest_name} on {platform} begins in 60 minutes.",
            ),
        ],
    },
    "contest_10m": {
        "spicy": [
            CopyTemplate(
                title="LOCK IN! {contest_name} in {minutes}m",
                body="Close Reels, open {platform}, crack knuckles. Rating gains await.",
            ),
            CopyTemplate(
                title="10-minute buzzer: {contest_name}",
                body="Your keyboard misses you. Time to farm some green ACs on {platform}.",
            ),
        ],
        "professional": [
            CopyTemplate(
                title="Starting in {minutes}m: {contest_name}",
                body="{platform} round begins shortly. Have your editor ready.",
            ),
            CopyTemplate(
                title="Final Call: {contest_name}",
                body="{contest_name} starts in {minutes} minutes on {platform}.",
            ),
        ],
    },
    "contest_delayed": {
        "spicy": [
            CopyTemplate(
                title="Queue chaos! {contest_name} got delayed",
                body="Shifted by +{delay_minutes}m (now {new_time}). Extra chai break unlocked on {platform}.",
            ),
            CopyTemplate(
                title="Hold your submissions — {contest_name} pushed back",
                body="{platform} moved start time by +{delay_minutes}m to {new_time}. Don't panic-refresh.",
            ),
        ],
        "professional": [
            CopyTemplate(
                title="Schedule Update: {contest_name} Delayed",
                body="{platform} shifted start time by +{delay_minutes} minutes. New start: {new_time}.",
            ),
            CopyTemplate(
                title="Rescheduled: {contest_name}",
                body="Start time postponed by +{delay_minutes}m (updated time: {new_time}).",
            ),
        ],
    },
    "rival_overtake": {
        "spicy": [
            CopyTemplate(
                title="SOS: @{rival} just overtook you!",
                body="They hit {rival_rating} (+{delta}) on {platform}. Are you letting that slide?",
            ),
            CopyTemplate(
                title="Plot twist: @{rival} climbed past you",
                body="Now {rival_rating} on {platform}. Open a {platform} medium and reclaim the throne.",
            ),
        ],
        "professional": [
            CopyTemplate(
                title="Leaderboard Update: @{rival} Surpassed Your Rating",
                body="@{rival} reached {rival_rating} on {platform}, ahead of your {user_rating}.",
            ),
            CopyTemplate(
                title="Rival Activity on {platform}",
                body="@{rival} moved to {rival_rating} (+{delta}).",
            ),
        ],
    },
    "streak_rescue": {
        "spicy": [
            CopyTemplate(
                title="Your {streak}-day streak is sweating!",
                body="Clock's ticking. One quick AC rescues the streak — zero effort? Zero glory.",
            ),
            CopyTemplate(
                title="Don't break the {streak}-day heater!",
                body="Just 1 solved problem today keeps the fire lit. You've got this, chef.",
            ),
        ],
        "professional": [
            CopyTemplate(
                title="Daily Streak Reminder ({streak} Days)",
                body="Solve one problem today to maintain your {streak}-day practice streak.",
            ),
            CopyTemplate(
                title="Practice Goal Reminder",
                body="Log 1 solve before midnight to keep your active streak alive.",
            ),
        ],
    },
}


class _SafeContext(dict):
    def __missing__(self, key: str) -> str:
        return ""


def render_notification(
    event_type: NotificationEventType,
    tone: NotificationTone = "spicy",
    *,
    seed: Optional[str] = None,
    **context: object,
) -> tuple[str, str]:
    """Render `(title, body)` cleanly for an alert event and tone."""
    tone_map = COPY_BANK[event_type]
    variants = tone_map.get(tone) or tone_map["spicy"]
    idx = 0
    if seed:
        digest = hashlib.sha256(seed.encode("utf-8")).digest()
        idx = digest[0] % len(variants)
    tpl = variants[idx]

    merged: Dict[str, object] = {
        "platform": "Codeforces",
        "contest_name": "Contest",
        "minutes": "10",
        "delay_minutes": "15",
        "new_time": "soon",
        "rival": "rival",
        "rival_rating": "0",
        "user_rating": "0",
        "delta": "0",
        "streak": "1",
    }
    for k, v in context.items():
        if k == "platform_id" and isinstance(v, str):
            merged["platform"] = PLATFORM_LABELS.get(v, v.title())
        elif v is not None:
            merged[k] = v

    safe = _SafeContext({k: str(v) for k, v in merged.items()})
    return tpl.title.format_map(safe).strip(), tpl.body.format_map(safe).strip()
