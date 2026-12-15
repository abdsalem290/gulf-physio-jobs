"""Field extraction from listing text: country, city, deadline, requirements, Arabic names."""
from __future__ import annotations

import re
from datetime import date

from dateutil import parser as dateparser

COUNTRIES: dict[str, list[str]] = {
    "KW": ["kuwait", "الكويت"],
    "QA": ["qatar", "doha", "قطر", "الدوحة"],
    "AE": ["united arab emirates", "uae", "u.a.e", "abu dhabi", "dubai", "sharjah", "al ain", "ajman", "ras al khaimah",
           "الإمارات", "أبوظبي", "دبي", "الشارقة", "العين"],
    "SA": ["saudi", "ksa", "riyadh", "jeddah", "dammam", "thuwal", "qassim", "buraidah", "taif", "makkah", "mecca", "medina", "abha", "al khobar",
           "السعودية", "الرياض", "جدة", "الدمام", "مكة", "المدينة"],
    "BH": ["bahrain", "manama", "isa town", "sakhir", "muharraq", "البحرين", "المنامة"],
    "OM": ["oman", "muscat", "sohar", "salalah", "nizwa", "سلطنة عمان", "عُمان", "مسقط"],
}
CITIES = ["Kuwait City", "Doha", "Abu Dhabi", "Dubai", "Sharjah", "Al Ain", "Ajman", "Riyadh", "Jeddah", "Dammam",
          "Thuwal", "Makkah", "Medina", "Abha", "Al Khobar", "Muscat", "Sohar", "Salalah", "Nizwa", "Manama", "Isa Town", "Sakhir"]

UNIVERSITY_AR: dict[str, str] = {
    "Kuwait University": "جامعة الكويت",
    "Qatar University": "جامعة قطر",
    "United Arab Emirates University": "جامعة الإمارات العربية المتحدة",
    "Khalifa University": "جامعة خليفة",
    "Mohammed Bin Rashid University of Medicine and Health Sciences": "جامعة محمد بن راشد للطب والعلوم الصحية",
    "King Saud University": "جامعة الملك سعود",
    "King Abdulaziz University": "جامعة الملك عبدالعزيز",
    "King Abdullah University of Science and Technology": "جامعة الملك عبدالله للعلوم والتقنية",
    "Sultan Qaboos University": "جامعة السلطان قابوس",
    "Alfaisal University": "جامعة الفيصل",
    "Qassim University": "جامعة القصيم",
    "Sulaiman Al Rajhi University": "جامعة سليمان الراجحي",
    "Weill Cornell Medicine-Qatar": "وايل كورنيل للطب - قطر",
    "Hamad Bin Khalifa University": "جامعة حمد بن خليفة",
    "RAK Medical and Health Sciences University": "جامعة رأس الخيمة للطب والعلوم الصحية",
    "Ajman University": "جامعة عجمان",
    "National University of Science and Technology": "الجامعة الوطنية للعلوم والتكنولوجيا",
    "Princess Nourah bint Abdulrahman University": "جامعة الأميرة نورة بنت عبدالرحمن",
    "Imam Abdulrahman Bin Faisal University": "جامعة الإمام عبدالرحمن بن فيصل",
    "University of Bahrain": "جامعة البحرين",
    "Arabian Gulf University": "جامعة الخليج العربي",
    "RCSI Medical University of Bahrain": "الجامعة الطبية - الكلية الملكية للجراحين في إيرلندا - البحرين",
}

RANK_AR = {"ASSISTANT": "أستاذ مساعد", "ASSOCIATE": "أستاذ مشارك", "FULL": "أستاذ"}


def detect_country(*texts: str, default: str | None = None) -> str | None:
    blob = " ".join(t for t in texts if t).lower()
    scores = {c: sum(len(re.findall(rf"(?<![a-z]){re.escape(k)}(?![a-z])", blob)) for k in keys) for c, keys in COUNTRIES.items()}
    best = max(scores, key=scores.get)
    return best if scores[best] > 0 else default


def detect_city(text: str) -> str | None:
    for c in CITIES:
        if re.search(rf"\b{re.escape(c)}\b", text or "", re.I):
            return c
    return None


_DEADLINE = re.compile(
    r"(?:closing\s+date|application\s+deadline|deadline|apply\s+by|applications?\s+close[sd]?(?:\s+on)?|"
    r"آخر\s+موعد(?:\s+للتقديم)?|الموعد\s+النهائي)\s*[:\-–]?\s*"
    r"(?P<d>\d{1,2}[\/\-.]\d{1,2}[\/\-.]\d{2,4}|\d{4}-\d{2}-\d{2}|\d{1,2}(?:st|nd|rd|th)?\s+[A-Za-z]+,?\s+\d{4}|[A-Za-z]+\s+\d{1,2}(?:st|nd|rd|th)?,?\s+\d{4})",
    re.I,
)


def detect_deadline(text: str, today: date | None = None) -> str | None:
    m = _DEADLINE.search(text or "")
    if not m:
        return None
    try:
        d = dateparser.parse(m.group("d"), dayfirst=True, fuzzy=True).date()
    except (ValueError, OverflowError):
        return None
    today = today or date.today()
    return d.isoformat() if d >= today else None


def is_expired(deadline_iso: str | None, today: date | None = None) -> bool:
    if not deadline_iso:
        return False
    return date.fromisoformat(deadline_iso) < (today or date.today())


_REQ_LINE = re.compile(
    r"\b(ph\.?d|m\.?d\.?|mbbs|doctorate|board|fellowship|publications?|teaching\s+experience|years?\s+of\s+experience|"
    r"research\s+(?:record|funding|grants?)|english|arabic|licen[cs]e)\b|دكتوراه|خبرة|نشر|أبحاث",
    re.I,
)


def extract_requirements(text: str, limit: int = 5) -> list[str]:
    reqs: list[str] = []
    for line in re.split(r"[\n\r•]|(?<=[.;])\s+", text or ""):
        line = re.sub(r"\s+", " ", line).strip(" -–*·")
        if 20 <= len(line) <= 220 and _REQ_LINE.search(line) and line not in reqs:
            reqs.append(line)
        if len(reqs) >= limit:
            break
    return reqs


def university_ar(name: str) -> str | None:
    for en, ar in UNIVERSITY_AR.items():
        if en.lower() in (name or "").lower():
            return ar
    return None


def arabic_title(ranks: list[str], title: str) -> str:
    rank = " / ".join(RANK_AR[r] for r in ranks)
    field = "الفسيولوجيا الطبية" if re.search(r"medical", title, re.I) else "علم وظائف الأعضاء (الفسيولوجيا)"
    return f"{rank} – {field}"
