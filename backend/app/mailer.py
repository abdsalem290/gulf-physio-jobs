"""Email delivery via Resend (HTTPS API) or any SMTP server."""
from __future__ import annotations

import asyncio
import logging
import smtplib
import ssl
from email.message import EmailMessage
from email.utils import make_msgid

import httpx

from .config import Settings

log = logging.getLogger(__name__)


class EmailNotConfigured(RuntimeError):
    pass


async def send_email(settings: Settings, recipients: list[str], subject: str, html: str, text: str) -> None:
    if not recipients:
        raise ValueError("No recipients")
    if settings.resend_api_key:
        await _send_resend(settings, recipients, subject, html, text)
    elif settings.smtp_host:
        await asyncio.to_thread(_send_smtp, settings, recipients, subject, html, text)
    else:
        raise EmailNotConfigured("Set RESEND_API_KEY or SMTP_HOST/SMTP_USER/SMTP_PASSWORD")
    log.info("email sent to %s", ", ".join(recipients))


async def _send_resend(settings: Settings, recipients: list[str], subject: str, html: str, text: str) -> None:
    async with httpx.AsyncClient(timeout=30) as client:
        r = await client.post(
            "https://api.resend.com/emails",
            headers={"Authorization": f"Bearer {settings.resend_api_key}"},
            json={"from": settings.email_from, "to": recipients, "subject": subject, "html": html, "text": text},
        )
        r.raise_for_status()


def _send_smtp(settings: Settings, recipients: list[str], subject: str, html: str, text: str) -> None:
    msg = EmailMessage()
    msg["Subject"] = subject
    msg["From"] = settings.email_from
    msg["To"] = ", ".join(recipients)
    msg["Message-ID"] = make_msgid(domain="gulfphysio.local")
    msg.set_content(text, charset="utf-8")
    msg.add_alternative(html, subtype="html", charset="utf-8")
    ctx = ssl.create_default_context()
    if settings.smtp_port == 465:
        with smtplib.SMTP_SSL(settings.smtp_host, settings.smtp_port, context=ctx, timeout=60) as s:
            _login_send(s, settings, msg)
    else:
        with smtplib.SMTP(settings.smtp_host, settings.smtp_port, timeout=60) as s:
            if settings.smtp_starttls:
                s.starttls(context=ctx)
            _login_send(s, settings, msg)


def _login_send(s: smtplib.SMTP, settings: Settings, msg: EmailMessage) -> None:
    if settings.smtp_user:
        s.login(settings.smtp_user, settings.smtp_password)
    s.send_message(msg)
