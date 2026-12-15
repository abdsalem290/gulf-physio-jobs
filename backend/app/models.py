"""API and pipeline data models (JSON shape mirrors the Android app's DTOs)."""
from __future__ import annotations

from pydantic import BaseModel, Field


class Fx(BaseModel):
    base: str = "JOD"
    jod_per_unit: dict[str, float]
    fetched_at: str
    source: str


class Salary(BaseModel):
    currency: str
    base_monthly: float | None = None
    allowances: dict[str, float] = Field(default_factory=dict)  # housing / transport / academic / other
    total_monthly: float | None = None
    estimated: bool = False
    note: str | None = None


class Job(BaseModel):
    id: str
    title: str
    title_ar: str | None = None
    university: str
    university_ar: str | None = None
    country: str  # KW QA AE SA OM BH
    city: str | None = None
    ranks: list[str]  # ASSISTANT / ASSOCIATE / FULL
    department: str | None = None
    salary: Salary
    total_monthly_jod: float
    deadline: str | None = None  # ISO date
    requirements: list[str] = Field(default_factory=list)
    apply_url: str
    source: str
    posted_date: str | None = None


class Report(BaseModel):
    id: str
    report_date: str
    generated_at: str
    fx: Fx
    by_country: dict[str, int]
    jobs: list[Job]
    email_sent: bool = False
    sources_checked: int = 0
    sources_failed: list[str] = Field(default_factory=list)


class TriggerRequest(BaseModel):
    send_email: bool = True
    send_push: bool = False
    recipients: list[str] | None = None


class DeviceRegistration(BaseModel):
    token: str
    locale: str = "en"
    platform: str = "android"


class EmailSettings(BaseModel):
    recipients: list[str]
    enabled: bool = True
    send_time: str = "14:00"
    timezone: str = "Asia/Amman"
