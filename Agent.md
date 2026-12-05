# CPTracker Engineering Invariants (Strict)

## 1. Zero-Regression & Backward Compatibility
- NEVER delete, rename, or break existing API response fields in `cptracker/backend/app/api/v1/` (`profiles.py`, `contests.py`). Additive fields only (with safe defaults).
- NEVER break existing tests in `cptracker/backend/tests/` (`test_providers.py`, `test_core.py`, `test_services.py`). Keep `fakes.py` working and expand it for new services.
- Keep all Flutter changes compatible with the existing feature-first layout (`cpclient/lib/features/*`, `cpclient/lib/data/*`, `cpclient/lib/core/*`).

## 2. Security & Secret Hygiene
- NEVER read, print, log, commit, or hardcode `.env`, `google-services.json`, `GoogleService-Info.plist`, API keys, or tokens. Read only `.env.example` for variable names.
- NEVER place LLM keys, Upstash tokens, DB URLs, or internal cron secrets inside `cpclient/`. All third-party secrets stay strictly on the FastAPI backend.
- NEVER send PII (emails, names, auth tokens) to any LLM. Send anonymized competitive programming metrics only.

## 3. Free-Tier Architecture Constraints
- Zero paid infrastructure. Use only free-tier primitives: FastAPI (Render), Upstash Redis (REST/async), Neon Postgres (`sqlalchemy[asyncio]` + `asyncpg`), Firebase Cloud Messaging (`firebase-admin` / `firebase_messaging`), `google-genai` SDK (Gemini) with `groq` fallback, and `home_widget`.
- Every external dependency (Redis, Postgres, FCM, Gemini, Groq) MUST support clean local/dev fallback or dependency injection so `pytest` and local runs pass even when env vars are unset.
- Use the official `google-genai` Python SDK (`from google import genai`)—NEVER the deprecated `google-generativeai` package.

## 4. Mandatory Verification Gate (After Every Task)
- Backend: Run `pytest -q` inside `cptracker/backend/`. Zero failures allowed.
- Client: Run `flutter analyze` and `flutter test` inside `cpclient/`. Zero errors allowed.
- Do NOT claim a phase is complete until you paste the exact command outputs proving all checks pass.