"""Bilingual (English + Arabic) HTML and plain-text daily report."""
from __future__ import annotations

from datetime import date
from pathlib import Path

from jinja2 import Environment, FileSystemLoader, select_autoescape

from .fx import threshold_in
from .models import Report

TEMPLATES = Path(__file__).parent / "templates"
_env = Environment(loader=FileSystemLoader(TEMPLATES), autoescape=select_autoescape(["html", "j2"]))

COUNTRY_CURRENCY = {"KW": "KWD", "QA": "QAR", "AE": "AED", "SA": "SAR", "OM": "OMR", "BH": "BHD"}
COUNTRY = {
    "KW": ("Kuwait", "الكويت", "🇰🇼"),
    "QA": ("Qatar", "قطر", "🇶🇦"),
    "AE": ("United Arab Emirates", "الإمارات", "🇦🇪"),
    "SA": ("Saudi Arabia", "السعودية", "🇸🇦"),
    "OM": ("Oman", "عُمان", "🇴🇲"),
    "BH": ("Bahrain", "البحرين", "🇧🇭"),
}
RANK = {
    "ASSISTANT": ("Assistant Professor", "أستاذ مساعد"),
    "ASSOCIATE": ("Associate Professor", "أستاذ مشارك"),
    "FULL": ("Professor", "أستاذ (بروفيسور)"),
}
ALLOWANCE = {
    "housing": ("Housing", "سكن"),
    "transport": ("Transport", "مواصلات"),
    "academic": ("Academic", "أكاديمي"),
    "other": ("Other", "أخرى"),
}
_ARABIC_DIGITS = str.maketrans("0123456789", "٠١٢٣٤٥٦٧٨٩")


def money(v: float | None, cur: str, ar: bool = False) -> str:
    if v is None:
        return "—"
    s = f"{v:,.0f}"
    if ar:
        return s.translate(_ARABIC_DIGITS).replace(",", "٬") + " " + {
            "JOD": "د.أ", "KWD": "د.ك", "QAR": "ر.ق", "AED": "د.إ", "SAR": "ر.س", "OMR": "ر.ع.", "BHD": "د.ب", "USD": "$"}.get(cur, cur)
    return f"{cur} {s}"


def fmt_date(iso: str | None, ar: bool = False) -> str:
    if not iso:
        return "مفتوح حتى إشغال الوظيفة" if ar else "Open until filled"
    d = date.fromisoformat(iso)
    if ar:
        months = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]
        return f"{d.day} {months[d.month - 1]} {d.year}".translate(_ARABIC_DIGITS)
    return d.strftime("%d %b %Y")


def _context(report: Report, min_jod: float) -> dict:
    summary = []
    for code, (en, ar, flag) in COUNTRY.items():
        jobs = [j for j in report.jobs if j.country == code]
        summary.append({
            "code": code, "en": en, "ar": ar, "flag": flag, "count": len(jobs),
            "top_jod": max((j.total_monthly_jod for j in jobs), default=None),
            "threshold": threshold_in(COUNTRY_CURRENCY[code], report.fx, min_jod),
            "currency": COUNTRY_CURRENCY[code],
        })
    return {
        "r": report, "summary": summary, "COUNTRY": COUNTRY, "RANK": RANK, "ALLOWANCE": ALLOWANCE,
        "money": money, "fmt_date": fmt_date, "min_jod": min_jod,
        "rank_en": lambda ranks: " / ".join(RANK[r][0] for r in ranks),
        "rank_ar": lambda ranks: " / ".join(RANK[r][1] for r in ranks),
        "report_date_en": fmt_date(report.report_date), "report_date_ar": fmt_date(report.report_date, True),
    }


def subject(report: Report) -> str:
    n = len(report.jobs)
    return (f"Gulf Physiology Faculty Jobs ≥ 5,000 JOD — {n} vacancies — {fmt_date(report.report_date)} | "
            f"وظائف الفسيولوجيا في الخليج — {str(n).translate(_ARABIC_DIGITS)} شاغر")


def render(report: Report, min_jod: float = 5000.0) -> tuple[str, str]:
    ctx = _context(report, min_jod)
    return _env.get_template("report.html.j2").render(**ctx), _env.get_template("report.txt.j2").render(**ctx)
