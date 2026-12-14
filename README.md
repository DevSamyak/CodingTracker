# CpTracker API (FastAPI)

Server side of the Krono Flutter port. It does what Krono's `src/api/*` + `dataNormalizer.ts` did on-device:
fetches Codeforces, LeetCode, CodeChef, and AtCoder data, normalises it
into one shape, and caches it.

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
| GET | `/health` | liveness |
| GET | `/api/v1/profiles/{platform}/{handle}` | normalised `UnifiedProfile` |
| POST | `/api/v1/profiles/batch` | refresh many profiles; per-item `error` instead of failing the batch |
| GET | `/api/v1/profiles/{platform}/{handle}/rating-history` | points for the rating chart |
| GET | `/api/v1/profiles/{platform}/{handle}/contest-history?limit=20` | newest-first, with rating deltas |
| GET | `/api/v1/profiles/{platform}/{handle}/activity?tzOffsetMinutes=330` | `{ "YYYY-MM-DD": count }` for streaks/heatmap |
| GET | `/api/v1/contests?platforms=codeforces,atcoder` | merged schedule + per-platform `warnings` |
| GET | `/api/v1/potd` | LeetCode daily card |
| POST | `/api/v1/coach/contest-review` | AI post-contest analysis (5 fresh analyses/day; cached unlimited) |

Errors: `{"error": {"code": "not_found|bad_request|upstream_error", "message": "..."}}` with 404 / 400 / 502.

`platform` ∈ codeforces, leetcode, codechef, atcoder.

## Tests
`python -m unittest discover -s tests -t .` (no network or extra packages needed; providers are tested
against fixtures through a fake `HttpClient`).

## Notes
- CodeChef and AtCoder use HTML/public endpoints and can break if those sites change layout.
- Cache uses the database `cache_entries` table with `last_fetched_at` + TTL checks (serving stale copies if upstream fails).
- Hosting from a datacenter IP may get blocked by some of these sites; if so, route through a proxy.


## Public deployment security

- Serve the website and API on one origin. Set `CPT_WEB_ORIGIN` to the exact HTTPS website origin on Render. The Vercel proxy uses relative URLs. Cross-origin browser access is disabled by default.
- Set `GOOGLE_CLIENT_ID` and a private, stable `JWT_SECRET` generated from at least 32 random bytes on the server. Google verifies identity. The server checks the signed cookie and the database session on each account request. Logout revokes the session.
- Public profiles and calculated contest feedback remain available to the mobile client. Only signed-in accounts can trigger AI generation. Fresh AI reviews are limited to five per account per UTC day across all handles. `CPT_DAILY_AI_LIMIT` defaults to 100 site-wide. The counters share the existing database. Cached reports do not consume a review. A generation attempt counts even if the AI provider fails. Set provider spending limits separately.
- Short request bursts are limited by client address per process. Users behind the same proxy may share that limit. The database counters survive restarts.
- Remote PostgreSQL connections require TLS and a valid server certificate. SQLite stays available locally. Verify disk encryption and backups in the database provider dashboard.
- Sign out removes downloaded browser caches. On a shared device choose **Sign out and clear this device** to also remove handles, reminders and saved practice progress for your account.
