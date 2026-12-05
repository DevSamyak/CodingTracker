from functools import lru_cache
from typing import List

from pydantic import AliasChoices, Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Environment variables use CPT_ prefix or standard cloud variable names (see .env.example)."""

    model_config = SettingsConfigDict(env_file=".env", env_prefix="CPT_", extra="ignore")

    clist_username: str = ""  # clist.by credentials — only needed for TopCoder
    clist_api_key: str = ""
    cors_origins: List[str] = ["*"]
    http_timeout_seconds: float = 20.0

    # Two-tier cache & SWR TTLs
    l1_ttl_seconds: int = 60
    profile_ttl_seconds: int = 1800
    profile_soft_ttl_seconds: int = 1800
    profile_hard_ttl_seconds: int = 86400
    history_ttl_seconds: int = 600
    contests_ttl_seconds: int = 900
    contests_soft_ttl_seconds: int = 900
    contests_near_soft_ttl_seconds: int = 300
    contests_hard_ttl_seconds: int = 21600
    potd_ttl_seconds: int = 3600

    # Circuit breaker & outbound rate limiting
    circuit_failure_threshold: int = 5
    circuit_open_seconds: int = 600

    # Cloud services (optional with graceful local fallbacks)
    database_url: str = Field(
        default="",
        validation_alias=AliasChoices("DATABASE_URL", "CPT_DATABASE_URL"),
    )
    local_sqlite_url: str = "sqlite+aiosqlite:///./cptracker_local.db"

    upstash_redis_rest_url: str = Field(
        default="",
        validation_alias=AliasChoices("UPSTASH_REDIS_REST_URL", "CPT_UPSTASH_REDIS_REST_URL"),
    )
    upstash_redis_rest_token: str = Field(
        default="",
        validation_alias=AliasChoices("UPSTASH_REDIS_REST_TOKEN", "CPT_UPSTASH_REDIS_REST_TOKEN"),
    )

    firebase_credentials_json: str = Field(
        default="",
        validation_alias=AliasChoices("FIREBASE_CREDENTIALS_JSON", "CPT_FIREBASE_CREDENTIALS_JSON"),
    )
    internal_cron_secret: str = Field(
        default="",
        validation_alias=AliasChoices("INTERNAL_CRON_SECRET", "CPT_INTERNAL_CRON_SECRET"),
    )
    gemini_api_key: str = Field(
        default="",
        validation_alias=AliasChoices("GEMINI_API_KEY", "CPT_GEMINI_API_KEY"),
    )
    groq_api_key: str = Field(
        default="",
        validation_alias=AliasChoices("GROQ_API_KEY", "CPT_GROQ_API_KEY"),
    )


@lru_cache
def get_settings() -> Settings:
    return Settings()
