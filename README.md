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
