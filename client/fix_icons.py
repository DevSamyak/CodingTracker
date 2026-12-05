#!/usr/bin/env python3
"""Replace material_design_icons_flutter (broken on new Flutter) with built-in Icons.

Run from your project root (the folder with pubspec.yaml):
    python3 fix_icons.py
"""
import os, re, sys

MAP = {
    "arrowRight": "arrow_forward_rounded",
    "codeBraces": "data_object_rounded",
    "trophy": "emoji_events_rounded",
    "trophyOutline": "emoji_events_outlined",
    "trophyVariantOutline": "emoji_events_outlined",
    "trashCanOutline": "delete_outline_rounded",
    "swordCross": "sports_martial_arts_rounded",
    "sword": "sports_martial_arts_outlined",
    "informationOutline": "info_outline_rounded",
    "codeTags": "code_rounded",
    "close": "close_rounded",
    "checkCircle": "check_circle_rounded",
    "calendarBlankOutline": "calendar_today_outlined",
    "bellOutline": "notifications_none_rounded",
    "viewDashboardOutline": "dashboard_outlined",
    "viewDashboard": "dashboard_rounded",
    "timerOutline": "timer_outlined",
    "target": "track_changes_rounded",
    "sync": "sync_rounded",
    "swapVertical": "swap_vert_rounded",
    "shieldCheck": "verified_user_rounded",
    "rocketLaunchOutline": "rocket_launch_outlined",
    "plusCircleOutline": "add_circle_outline_rounded",
    "openInNew": "open_in_new_rounded",
    "moonWaningCrescent": "nightlight_round",
    "fire": "local_fire_department_rounded",
    "earth": "public_rounded",
    "cogOutline": "settings_outlined",
    "codeJson": "integration_instructions_outlined",
    "codeBrackets": "data_array_rounded",
    "cloudOffOutline": "cloud_off_rounded",
    "chevronUp": "keyboard_arrow_up_rounded",
    "chevronDown": "keyboard_arrow_down_rounded",
    "chevronRight": "chevron_right_rounded",
    "chefHat": "restaurant_rounded",
    "checkDecagram": "verified_rounded",
    "chartTimelineVariantShimmer": "show_chart_rounded",
    "calendarPlus": "edit_calendar_rounded",
    "calendarMonthOutline": "calendar_month_outlined",
    "calendarClock": "schedule_rounded",
    "bellRingOutline": "notifications_active_outlined",
    "bellRing": "notifications_active_rounded",
    "arrowUpBold": "arrow_upward_rounded",
    "arrowDownBold": "arrow_downward_rounded",
    "arrowTopRight": "north_east_rounded",
    "arrowLeft": "arrow_back_rounded",
    "apps": "apps_rounded",
    "alphaACircle": "abc_rounded",
    "alertCircle": "error_rounded",
    "accountPlusOutline": "person_add_alt_outlined",
    "accountOffOutline": "person_off_outlined",
    "accountGroupOutline": "groups_outlined",
}
IMPORT = re.compile(r"^import 'package:material_design_icons_flutter/[^']*';\n", re.M)

if not os.path.exists("pubspec.yaml"):
    sys.exit("Run this from the project root (where pubspec.yaml is).")

unknown = set()
changed = 0
for root, _, files in os.walk("lib"):
    for f in files:
        if not f.endswith(".dart"):
            continue
        p = os.path.join(root, f)
        s = open(p, encoding="utf-8").read()
        o = s
        s = IMPORT.sub("", s)
        def sub(m):
            n = m.group(1)
            if n in MAP:
                return "Icons." + MAP[n]
            unknown.add(n)
            return m.group(0)
        s = re.sub(r"MdiIcons\.([A-Za-z0-9]+)", sub, s)
        if s != o:
            open(p, "w", encoding="utf-8").write(s)
            changed += 1

pub = open("pubspec.yaml", encoding="utf-8").read()
pub2 = re.sub(r"^\s*material_design_icons_flutter:.*\n", "", pub, flags=re.M)
if pub2 != pub:
    open("pubspec.yaml", "w", encoding="utf-8").write(pub2)

print(f"Updated {changed} Dart files; removed material_design_icons_flutter from pubspec.")
if unknown:
    print("No mapping for:", ", ".join(sorted(unknown)), "- replace these by hand with Icons.*")
print("Now run: flutter clean && flutter pub get && flutter analyze")
