"""Orchestration used by the cron jobs and the API."""
from __future__ import annotations

import asyncio
import logging
from datetime import datetime
from zoneinfo import ZoneInfo

from . import email_report
from .config import Settings
from .mailer import send_email
from .models import Report
from .pipeline import build_report
from .push import send_daily_push
from .storage import Storage

log = logging.getLogger(__name__)
_build_lock = asyncio.Lock()


class ReportService:
    def __init__(self, settings: Settings, storage: Storage):
        self.settings = settings
        self.storage = storage

    def email_settings(self):
        return self.storage.email_settings(self.settings.default_recipients, self.settings.timezone,
                                           self.settings.dispatch_time)

    async def prepare(self, kind: str = "scheduled") -> Report:
        """Crawl and store a report (13:15 by default, so 14:00 dispatch is instant)."""
        async with _build_lock:
            return await build_report(self.settings, self.storage, kind=kind)

    async def dispatch_daily(self) -> Report:
        """2:00 PM job: email both professors and push to the app. Idempotent per day."""
        today = datetime.now(ZoneInfo(self.settings.timezone)).date().isoformat()
        report = self.storage.report_for_date(today) or await self.prepare("scheduled")
        if self.storage.was_dispatched(report.id):
            log.info("report %s already dispatched", report.id)
            return report
        return await self.deliver(report, send_email_flag=True, send_push_flag=True)

    async def trigger_now(self, send_email_flag: bool, send_push_flag: bool, recipients: list[str] | None) -> Report:
        """In-app "Trigger 2:00 PM Report & Email Now"."""
        report = await self.prepare("manual")
        return await self.deliver(report, send_email_flag, send_push_flag, recipients)

    async def deliver(self, report: Report, send_email_flag: bool, send_push_flag: bool,
                      recipients: list[str] | None = None) -> Report:
        cfg = self.email_settings()
        email_ok = False
        if send_email_flag and cfg.enabled:
            to = recipients or cfg.recipients
            html, text = email_report.render(report, self.settings.min_monthly_jod)
            try:
                await send_email(self.settings, to, email_report.subject(report), html, text)
                email_ok = True
            except Exception as exc:  # noqa: BLE001 - report must still reach the app
                log.error("email failed: %s", exc)
        push_ok = False
        if send_push_flag:
            try:
                push_ok = await asyncio.to_thread(send_daily_push, self.settings, report)
            except Exception as exc:  # noqa: BLE001
                log.error("push failed: %s", exc)
        self.storage.mark_dispatched(report.id, email_ok, push_ok)
        return report.model_copy(update={"email_sent": email_ok})
