"""Runtime configuration, read from environment variables (see .env.example)."""
from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent


def _env(name: str, default: str = "") -> str:
    return os.environ.get(name, default).strip()


def _bool(name: str, default: bool) -> bool:
    v = os.environ.get(name)
    return default if v is None else v.strip().lower() in {"1", "true", "yes", "on"}


@dataclass(frozen=True)
class Settings:
    api_key: str = field(default_factory=lambda: _env("API_KEY"))
    timezone: str = field(default_factory=lambda: _env("TIMEZONE", "Asia/Amman"))
    prepare_time: str = field(default_factory=lambda: _env("PREPARE_TIME", "13:15"))
    dispatch_time: str = field(default_factory=lambda: _env("DISPATCH_TIME", "14:00"))
    run_scheduler: bool = field(default_factory=lambda: _bool("RUN_IN_PROCESS_SCHEDULER", True))

    email_from: str = field(default_factory=lambda: _env("EMAIL_FROM", "Gulf Physiology Jobs <reports@example.com>"))
    default_recipients: tuple[str, ...] = field(
        default_factory=lambda: tuple(
            r.strip()
            for r in _env("DEFAULT_RECIPIENTS", "").split(",")
            if r.strip()
        )
    )
    resend_api_key: str = field(default_factory=lambda: _env("RESEND_API_KEY"))
    smtp_host: str = field(default_factory=lambda: _env("SMTP_HOST"))
    smtp_port: int = field(default_factory=lambda: int(_env("SMTP_PORT", "587") or 587))
    smtp_user: str = field(default_factory=lambda: _env("SMTP_USER"))
    smtp_password: str = field(default_factory=lambda: _env("SMTP_PASSWORD"))
    smtp_starttls: bool = field(default_factory=lambda: _bool("SMTP_STARTTLS", True))

    firebase_credentials: str = field(default_factory=lambda: _env("FIREBASE_CREDENTIALS"))
    fcm_topic: str = field(default_factory=lambda: _env("FCM_TOPIC", "physiology_daily_alerts"))

    min_monthly_jod: float = field(default_factory=lambda: float(_env("MIN_MONTHLY_JOD", "5000") or 5000))
    unknown_salary_policy: str = field(default_factory=lambda: _env("UNKNOWN_SALARY_POLICY", "estimate").lower())

    database_path: str = field(default_factory=lambda: _env("DATABASE_PATH", str(BASE_DIR.parent / "data" / "gulfphysio.db")))
    sources_file: str = field(default_factory=lambda: _env("SOURCES_FILE", str(BASE_DIR / "sources.yaml")))
    salary_scales_file: str = field(default_factory=lambda: _env("SALARY_SCALES_FILE", str(BASE_DIR / "salary_scales.yaml")))
    manual_listings_file: str = field(
        default_factory=lambda: _env("MANUAL_LISTINGS_FILE", str(BASE_DIR.parent / "data" / "manual_listings.yaml"))
    )
    max_detail_pages_per_source: int = field(default_factory=lambda: int(_env("MAX_DETAIL_PAGES", "25") or 25))
    user_agent: str = field(
        default_factory=lambda: _env(
            "USER_AGENT",
            "Mozilla/5.0 (compatible; GulfPhysioJobsBot/1.0; academic job alerts)",
        )
    )


def get_settings() -> Settings:
    return Settings()
