# CpTracker API (FastAPI)

Backend service for the Codly / Krono Flutter app. Fetches and normalizes competitive programming data for **Codeforces**, **LeetCode**, **CodeChef**, and **AtCoder**, serves contest schedules and POTD, dispatches FCM notifications, and runs deterministic + LLM-assisted post-contest coaching.

## Run

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
# docs: http://localhost:8000/docs
```

## Endpoints (all JSON, camelCase)

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Liveness and Redis / database availability |
| GET | `/api/v1/profiles/{platform}/{handle}` | Normalized `UnifiedProfile` |
| POST | `/api/v1/profiles/batch` | Refresh many profiles with per-item errors and freshness metadata |
| GET | `/api/v1/profiles/{platform}/{handle}/rating-history` | Points for the rating chart |
| GET | `/api/v1/profiles/{platform}/{handle}/contest-history?limit=20` | Newest-first contest history with `contestId` and rating deltas |
| GET | `/api/v1/profiles/{platform}/{handle}/activity?tzOffsetMinutes=330` | `{ "YYYY-MM-DD": count }` for streaks and heatmap |
| GET | `/api/v1/contests?platforms=codeforces,atcoder` | Merged contest schedule + per-platform `warnings` |
| GET | `/api/v1/potd` | LeetCode daily problem |
| POST | `/api/v1/notifications/register-device` | Register device token, handles, rivals, quiet hours, and tone |
| PATCH | `/api/v1/notifications/preferences` | Update notification preferences and tracked rivals |
| POST | `/api/v1/coach/contest-review` | Contest analysis, deterministic signals, upsolve targets, and 7-day plan |
| POST | `/internal/jobs/dispatch-alerts` | Cron-protected (`X-Cron-Secret`) rival/streak alert dispatcher |
| POST | `/internal/jobs/sync-catalog` | Cron-protected (`X-Cron-Secret`) Codeforces problem catalog sync |

Errors: `{"error": {"code": "not_found|bad_request|upstream_error", "message": "..."}}` with `404` / `400` / `502`.

`platform` ∈ `codeforces`, `leetcode`, `codechef`, `atcoder`.

## Contest Analysis Notes
- **Codeforces:** Accepts internal contest IDs, `#round` numbers (resolved via contest history), and history keys.
- **AtCoder:** Matches contest submission windows and tags solved/unsolved tasks.
- **LeetCode:** Evaluates the selected attended round directly from `contest-history` (public GraphQL omits per-contest submission verdicts).

## Tests

```bash
pytest
# or:
python -m unittest discover -s tests -t .
```

All tests run offline against fixtures and fake HTTP/cache/LLM doubles.

## Notes
- CodeChef and AtCoder rely on HTML/external feeds that can change upstream.
- Upstash Redis caches provider results and enforces refresh/coach rate limits when configured.
- PostgreSQL (via `DATABASE_URL`) stores profile snapshots, notification devices, problem catalog, and coach reports; local development defaults to SQLite.
- Gemini / Groq keys (`GEMINI_API_KEY`, `GROQ_API_KEY`) power LangChain LCEL structured coaching; when unset or rate-limited, the service falls back to deterministic coaching.
