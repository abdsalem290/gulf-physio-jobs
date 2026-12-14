"""SQLite persistence: reports, devices, email settings, first-seen jobs."""
from __future__ import annotations

import json
import sqlite3
import threading
from datetime import datetime, timezone
from pathlib import Path

from .models import EmailSettings, Report

_SCHEMA = """
CREATE TABLE IF NOT EXISTS reports (
    id TEXT PRIMARY KEY,
    report_date TEXT NOT NULL,
    generated_at TEXT NOT NULL,
    kind TEXT NOT NULL,             -- scheduled | manual
    email_sent INTEGER NOT NULL DEFAULT 0,
    push_sent INTEGER NOT NULL DEFAULT 0,
    payload TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_reports_date ON reports(report_date);
CREATE TABLE IF NOT EXISTS devices (token TEXT PRIMARY KEY, locale TEXT, platform TEXT, updated_at TEXT);
CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS seen_jobs (job_id TEXT PRIMARY KEY, first_seen TEXT NOT NULL);
"""


class Storage:
    def __init__(self, path: str):
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        self._conn = sqlite3.connect(path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._lock = threading.Lock()
        with self._lock:
            self._conn.executescript(_SCHEMA)

    # ---- reports ----
    def save_report(self, report: Report, kind: str) -> None:
        with self._lock, self._conn:
            self._conn.execute(
                "INSERT OR REPLACE INTO reports(id, report_date, generated_at, kind, email_sent, payload) VALUES (?,?,?,?,?,?)",
                (report.id, report.report_date, report.generated_at, kind, int(report.email_sent), report.model_dump_json()),
            )

    def mark_dispatched(self, report_id: str, email_sent: bool, push_sent: bool) -> None:
        with self._lock, self._conn:
            row = self._conn.execute("SELECT payload FROM reports WHERE id=?", (report_id,)).fetchone()
            if row:
                data = json.loads(row["payload"])
                data["email_sent"] = email_sent
                self._conn.execute(
                    "UPDATE reports SET email_sent=?, push_sent=?, payload=? WHERE id=?",
                    (int(email_sent), int(push_sent), json.dumps(data, ensure_ascii=False), report_id),
                )

    def latest_report(self, kind: str | None = None) -> Report | None:
        q = "SELECT payload FROM reports" + (" WHERE kind=?" if kind else "") + " ORDER BY generated_at DESC LIMIT 1"
        with self._lock:
            row = self._conn.execute(q, (kind,) if kind else ()).fetchone()
        return Report.model_validate_json(row["payload"]) if row else None

    def report_for_date(self, report_date: str, kind: str = "scheduled") -> Report | None:
        with self._lock:
            row = self._conn.execute(
                "SELECT payload FROM reports WHERE report_date=? AND kind=? ORDER BY generated_at DESC LIMIT 1",
                (report_date, kind),
            ).fetchone()
        return Report.model_validate_json(row["payload"]) if row else None

    def was_dispatched(self, report_id: str) -> bool:
        with self._lock:
            row = self._conn.execute("SELECT email_sent, push_sent FROM reports WHERE id=?", (report_id,)).fetchone()
        return bool(row and (row["email_sent"] or row["push_sent"]))

    # ---- seen jobs ("new" flag) ----
    def first_seen(self, job_ids: list[str]) -> dict[str, str]:
        now = datetime.now(timezone.utc).isoformat()
        with self._lock, self._conn:
            for jid in job_ids:
                self._conn.execute("INSERT OR IGNORE INTO seen_jobs(job_id, first_seen) VALUES (?,?)", (jid, now))
            rows = self._conn.execute(
                f"SELECT job_id, first_seen FROM seen_jobs WHERE job_id IN ({','.join('?' * len(job_ids))})", job_ids
            ).fetchall() if job_ids else []
        return {r["job_id"]: r["first_seen"] for r in rows}

    # ---- devices ----
    def upsert_device(self, token: str, locale: str, platform: str) -> None:
        with self._lock, self._conn:
            self._conn.execute(
                "INSERT OR REPLACE INTO devices(token, locale, platform, updated_at) VALUES (?,?,?,?)",
                (token, locale, platform, datetime.now(timezone.utc).isoformat()),
            )

    def device_tokens(self) -> list[str]:
        with self._lock:
            return [r["token"] for r in self._conn.execute("SELECT token FROM devices").fetchall()]

    # ---- email settings ----
    def email_settings(self, default_recipients: tuple[str, ...], tz: str, send_time: str) -> EmailSettings:
        with self._lock:
            row = self._conn.execute("SELECT value FROM settings WHERE key='email'").fetchone()
        if row:
            s = EmailSettings.model_validate_json(row["value"])
            return s.model_copy(update={"timezone": tz, "send_time": send_time})
        return EmailSettings(recipients=list(default_recipients), enabled=True, send_time=send_time, timezone=tz)

    def save_email_settings(self, s: EmailSettings) -> None:
        with self._lock, self._conn:
            self._conn.execute("INSERT OR REPLACE INTO settings(key, value) VALUES ('email', ?)", (s.model_dump_json(),))
