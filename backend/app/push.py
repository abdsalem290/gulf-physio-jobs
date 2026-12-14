"""High-priority FCM data message at 2:00 PM (optional; needs FIREBASE_CREDENTIALS)."""
from __future__ import annotations

import logging

from .config import Settings
from .models import Report

log = logging.getLogger(__name__)
_app = None


def _firebase(settings: Settings):
    global _app
    if _app is None and settings.firebase_credentials:
        import firebase_admin
        from firebase_admin import credentials

        _app = firebase_admin.initialize_app(credentials.Certificate(settings.firebase_credentials))
    return _app


def send_daily_push(settings: Settings, report: Report) -> bool:
    app = _firebase(settings)
    if app is None:
        log.info("FCM not configured; skipping push (the app's own 2:00 PM alarm still fires)")
        return False
    from firebase_admin import messaging

    message = messaging.Message(
        topic=settings.fcm_topic,
        data={"type": "daily_report", "report_id": report.id, "count": str(len(report.jobs))},
        android=messaging.AndroidConfig(priority="high", ttl=6 * 3600),
    )
    messaging.send(message, app=app)
    log.info("FCM push sent to topic %s", settings.fcm_topic)
    return True
