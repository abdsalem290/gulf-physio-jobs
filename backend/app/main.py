"""FastAPI app + in-process 2:00 PM (UTC+3) scheduler.

Run:  uvicorn app.main:app --host 0.0.0.0 --port 8000
"""
from __future__ import annotations

import logging
import secrets
from contextlib import asynccontextmanager

from apscheduler.schedulers.asyncio import AsyncIOScheduler
from apscheduler.triggers.cron import CronTrigger
from fastapi import Depends, FastAPI, Header, HTTPException
from fastapi.responses import HTMLResponse, Response

from . import email_report
from .config import get_settings
from .fx import fetch_rates
from .models import DeviceRegistration, EmailSettings, Fx, Report, TriggerRequest
from .service import ReportService
from .storage import Storage

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
log = logging.getLogger("gulfphysio")

settings = get_settings()
storage = Storage(settings.database_path)
service = ReportService(settings, storage)
scheduler = AsyncIOScheduler(timezone=settings.timezone)


def _cron(hhmm: str) -> CronTrigger:
    h, m = hhmm.split(":")
    return CronTrigger(hour=int(h), minute=int(m), timezone=settings.timezone)


@asynccontextmanager
async def lifespan(_: FastAPI):
    if settings.run_scheduler:
        scheduler.add_job(service.prepare, _cron(settings.prepare_time), id="prepare",
                          misfire_grace_time=3600, coalesce=True, replace_existing=True)
        scheduler.add_job(service.dispatch_daily, _cron(settings.dispatch_time), id="dispatch",
                          misfire_grace_time=3600, coalesce=True, replace_existing=True)
        scheduler.start()
        log.info("scheduler on: prepare %s, dispatch %s (%s)", settings.prepare_time, settings.dispatch_time,
                 settings.timezone)
    yield
    if scheduler.running:
        scheduler.shutdown(wait=False)


app = FastAPI(title="Gulf Physiology Jobs API", version="1.0.0", lifespan=lifespan)


def require_key(x_api_key: str | None = Header(default=None)) -> None:
    if settings.api_key and not secrets.compare_digest(x_api_key or "", settings.api_key):
        raise HTTPException(status_code=401, detail="Invalid API key")


@app.get("/health")
async def health() -> dict:
    jobs = {j.id: str(j.next_run_time) for j in scheduler.get_jobs()} if scheduler.running else {}
    return {"ok": True, "timezone": settings.timezone, "next_runs": jobs}


@app.get("/api/reports/latest", response_model=Report, dependencies=[Depends(require_key)])
async def latest_report() -> Report:
    report = storage.latest_report("scheduled") or storage.latest_report()
    if report is None:
        report = await service.prepare("scheduled")
    return report


@app.post("/api/reports/trigger", response_model=Report, dependencies=[Depends(require_key)])
async def trigger(body: TriggerRequest) -> Report:
    return await service.trigger_now(body.send_email, body.send_push, body.recipients)


@app.get("/api/fx", response_model=Fx, dependencies=[Depends(require_key)])
async def fx() -> Fx:
    return await fetch_rates()


@app.post("/api/devices", status_code=204, response_class=Response, dependencies=[Depends(require_key)])
async def register_device(body: DeviceRegistration) -> Response:
    storage.upsert_device(body.token, body.locale, body.platform)
    return Response(status_code=204)


@app.get("/api/settings/email", response_model=EmailSettings, dependencies=[Depends(require_key)])
async def get_email_settings() -> EmailSettings:
    return service.email_settings()


@app.put("/api/settings/email", response_model=EmailSettings, dependencies=[Depends(require_key)])
async def put_email_settings(body: EmailSettings) -> EmailSettings:
    cleaned = body.model_copy(update={"recipients": list(dict.fromkeys(r.strip() for r in body.recipients if r.strip()))})
    storage.save_email_settings(cleaned)
    return service.email_settings()


# For hosts without an always-on process (Cloud Run, Render cron, GitHub Actions): call these from an external cron.
@app.post("/api/cron/prepare", response_model=Report, dependencies=[Depends(require_key)])
async def cron_prepare() -> Report:
    return await service.prepare("scheduled")


@app.post("/api/cron/dispatch", response_model=Report, dependencies=[Depends(require_key)])
async def cron_dispatch() -> Report:
    return await service.dispatch_daily()


@app.get("/api/reports/latest/email-preview", response_class=HTMLResponse, dependencies=[Depends(require_key)])
async def email_preview() -> str:
    report = storage.latest_report()
    if report is None:
        raise HTTPException(404, "No report yet")
    return email_report.render(report, settings.min_monthly_jod)[0]
