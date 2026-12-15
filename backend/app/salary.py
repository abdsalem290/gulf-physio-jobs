"""Salary extraction from free text (EN/AR) and GCC package estimation."""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path

import yaml

from .models import Salary

CURRENCY_TOKENS: list[tuple[str, str]] = [
    (r"BHD|B\.?D\.?|Bahraini\s+Dinars?|د\.?\s?ب|دينار\s+بحريني", "BHD"),
    (r"KWD|K\.?D\.?|Kuwaiti\s+Dinars?|د\.?\s?ك|دينار(?:\s+كويتي)?", "KWD"),
    (r"QAR|Q\.?R\.?|Qatari\s+Riyals?|ر\.?\s?ق|ريال\s+قطري", "QAR"),
    (r"AED|Dhs?\.?|Dirhams?|د\.?\s?إ|درهم", "AED"),
    (r"SAR|S\.?R\.?|Saudi\s+Riyals?|ر\.?\s?س|ريال\s+سعودي", "SAR"),
    (r"OMR|R\.?O\.?|Omani\s+Rials?|ر\.?\s?ع|ريال\s+عماني", "OMR"),
    (r"USD|US\$|\$|دولار", "USD"),
]
_CUR_ALT = "|".join(f"(?P<c{i}>(?<![A-Za-z])(?:{p})(?![A-Za-z]))" for i, (p, _) in enumerate(CURRENCY_TOKENS))
_NUM = r"(?P<n{tag}>\d{{1,3}}(?:[,\s]\d{{3}})+|\d+(?:\.\d+)?)\s*(?P<k{tag}>[kK](?![A-Za-z]))?"
_AMOUNT = re.compile(
    rf"(?:(?:{_CUR_ALT})\s*{_NUM.format(tag='a')}(?:\s*(?:-|–|to|إلى)\s*{_NUM.format(tag='b')})?)"
    rf"|(?:{_NUM.format(tag='c')}(?:\s*(?:-|–|to|إلى)\s*{_NUM.format(tag='d')})?\s*(?:{_CUR_ALT.replace('?P<c', '?P<d')}))",
    re.IGNORECASE,
)

_ANNUAL = re.compile(r"per\s+(?:annum|year)|annual|yearly|p\.?\s?a\.?\b|/\s*year|سنوي|في\s+السنة|سنويا", re.I)
_MONTHLY = re.compile(r"per\s+month|monthly|/\s*month|p\.?\s?m\.?\b|شهري|في\s+الشهر|شهريا", re.I)

ALLOWANCE_KEYS = {
    "housing": re.compile(r"housing|accommodation|rent|سكن|إسكان", re.I),
    "transport": re.compile(r"transport|car\s+allowance|مواصلات|نقل", re.I),
    "academic": re.compile(r"academic\s+allowance|teaching\s+allowance|research\s+allowance|بدل\s+(?:أكاديمي|تدريس|بحث)|علاوة\s+جامعية", re.I),
    "other": re.compile(r"(?:other|living|cost\s+of\s+living|social|family)\s+allowance|بدل\s+(?:معيشة|اجتماعي)", re.I),
}


@dataclass
class _Amount:
    value: float
    currency: str
    annual: bool
    kind: str  # base / housing / transport / academic / other


def _num(raw: str | None, k: str | None) -> float | None:
    if not raw:
        return None
    v = float(re.sub(r"[,\s]", "", raw))
    return v * 1000 if k else v


def _currency(m: re.Match) -> str | None:
    for i, (_, code) in enumerate(CURRENCY_TOKENS):
        if m.group(f"c{i}") or m.group(f"d{i}"):
            return code
    return None


def _segments(text: str) -> list[str]:
    return [s.strip() for s in re.split(r"[\n\r•;]|(?<=[.!?])\s+", text) if s.strip()]


def extract_amounts(text: str) -> list[_Amount]:
    out: list[_Amount] = []
    for seg in _segments(text or ""):
        matches = list(_AMOUNT.finditer(seg))
        for i, m in enumerate(matches):
            cur = _currency(m)
            lo = _num(m.group("na") or m.group("nc"), m.group("ka") or m.group("kc"))
            hi = _num(m.group("nb") or m.group("nd"), m.group("kb") or m.group("kd"))
            if cur is None or lo is None:
                continue
            value = (lo + hi) / 2 if hi else lo
            # The label of an amount is the text between the previous amount and this one.
            before = seg[(matches[i - 1].end() if i else 0): m.start()][-80:]
            after = seg[m.end(): (matches[i + 1].start() if i + 1 < len(matches) else m.end() + 40)][:40]
            kind = next((k for k, p in ALLOWANCE_KEYS.items() if p.search(before)), "base")
            annual = bool(_ANNUAL.search(after)) or (bool(_ANNUAL.search(before)) and not _MONTHLY.search(after))
            # Heuristic: a figure far above any plausible monthly salary is annual.
            if not annual and _looks_annual(value, cur):
                annual = True
            out.append(_Amount(value, cur, annual, kind))
    return out


_MONTHLY_CEILING = {"KWD": 6000, "BHD": 7000, "OMR": 7000, "QAR": 90000, "AED": 90000, "SAR": 90000, "USD": 25000}


def _looks_annual(value: float, cur: str) -> bool:
    return value > _MONTHLY_CEILING.get(cur, 1e12)


def parse_salary(text: str, default_currency: str) -> Salary | None:
    """Build a monthly package (base + allowances) from a listing's text, or None if no figure is stated."""
    amounts = extract_amounts(text)
    if not amounts:
        return None
    # Prefer the currency mentioned most; ties → country currency.
    counts: dict[str, int] = {}
    for a in amounts:
        counts[a.currency] = counts.get(a.currency, 0) + 1
    currency = max(counts, key=lambda c: (counts[c], c == default_currency))
    base: float | None = None
    allowances: dict[str, float] = {}
    for a in amounts:
        if a.currency != currency:
            continue
        monthly = a.value / 12 if a.annual else a.value
        if a.kind == "base":
            base = max(base or 0.0, monthly)
        else:
            allowances[a.kind] = max(allowances.get(a.kind, 0.0), monthly)
    total = (base or 0.0) + sum(allowances.values())
    if total <= 0:
        return None
    return Salary(
        currency=currency,
        base_monthly=round(base, 2) if base else None,
        allowances={k: round(v, 2) for k, v in allowances.items()},
        total_monthly=round(total, 2),
        estimated=False,
        note="Package parsed from the advertisement (ranges use the midpoint).",
    )


@dataclass
class SalaryScales:
    """Indicative monthly packages per country/institution and rank (salary_scales.yaml)."""

    data: dict = field(default_factory=dict)

    @classmethod
    def load(cls, path: str) -> "SalaryScales":
        p = Path(path)
        return cls(yaml.safe_load(p.read_text(encoding="utf-8")) if p.exists() else {})

    def estimate(self, country: str, institution: str, ranks: list[str]) -> Salary | None:
        c = self.data.get(country) or {}
        table = None
        for key, inst_table in (c.get("institutions") or {}).items():
            if key.lower() in institution.lower():
                table = inst_table
                break
        table = table or c.get("default")
        if not table:
            return None
        # Use the lowest eligible rank: the conservative figure for the threshold test.
        for rank in ranks:
            total = (table or {}).get(rank)
            if total:
                return Salary(
                    currency=c.get("currency", "USD"),
                    total_monthly=float(total),
                    estimated=True,
                    note="Salary not stated in the advert; the figure is a rough estimate from salary_scales.yaml.",
                )
        return None
