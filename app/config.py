from functools import lru_cache
from typing import List

from pydantic import AliasChoices, Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Environment variables use CPT_ prefix or standard cloud variable names (see .env.example)."""

    model_config = SettingsConfigDict(env_file=".env", env_prefix="CPT_", extra="ignore")

    cors_origins: List[str] = Field(default_factory=list)
    daily_ai_limit: int = Field(default=100, ge=0)
    google_client_id: str = Field(default="", validation_alias=AliasChoices("GOOGLE_CLIENT_ID", "CPT_GOOGLE_CLIENT_ID"))
    jwt_secret: str = Field(default="", repr=False, validation_alias=AliasChoices("JWT_SECRET", "CPT_JWT_SECRET"))
    web_dir: str = ""
    web_origin: str = ""
    http_timeout_seconds: float = 20.0

    # Cache TTLs (seconds)
    profile_ttl_seconds: int = 1800
    history_ttl_seconds: int = 600
    contests_ttl_seconds: int = 900
    potd_ttl_seconds: int = 3600

    # Cloud services (optional with graceful local fallbacks)
    database_url: str = Field(
        default="",
        validation_alias=AliasChoices("DATABASE_URL", "CPT_DATABASE_URL"),
    )
    local_sqlite_url: str = "sqlite+aiosqlite:///./cptracker_local.db"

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
