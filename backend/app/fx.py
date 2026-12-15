"""Daily FX rates for KWD, QAR, AED, SAR, OMR, BHD (and USD) against JOD."""
from __future__ import annotations

import logging
from datetime import datetime, timezone

import httpx

from .models import Fx

log = logging.getLogger(__name__)

CURRENCIES = ("KWD", "QAR", "AED", "SAR", "OMR", "BHD", "USD")

# JOD per 1 unit. JOD, QAR, AED, SAR, OMR, BHD are USD-pegged; KWD is basket-pegged (approximate).
FALLBACK_JOD_PER_UNIT: dict[str, float] = {
    "JOD": 1.0,
    "USD": 0.709,
    "KWD": 2.309,
    "QAR": 0.19478,
    "AED": 0.19305,
    "SAR": 0.18904,
    "OMR": 1.8416,
    "BHD": 1.8857,
}

# Free, key-less endpoints; the first that answers wins.
PROVIDERS = (
    ("open.er-api.com", "https://open.er-api.com/v6/latest/JOD"),
    ("fawazahmed0/currency-api", "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/jod.json"),
)


def _parse(provider: str, payload: dict) -> dict[str, float]:
    """Both providers return 'units of X per 1 JOD'; invert to 'JOD per 1 X'."""
    if provider == "open.er-api.com":
        per_jod = payload.get("rates", {})
    else:
        per_jod = {k.upper(): v for k, v in payload.get("jod", {}).items()}
    out: dict[str, float] = {"JOD": 1.0}
    for cur in CURRENCIES:
        v = per_jod.get(cur)
        if v:
            out[cur] = round(1.0 / float(v), 6)
    return out


async def fetch_rates(client: httpx.AsyncClient | None = None) -> Fx:
    own = client is None
    client = client or httpx.AsyncClient(timeout=15)
    try:
        for name, url in PROVIDERS:
            try:
                r = await client.get(url)
                r.raise_for_status()
                rates = _parse(name, r.json())
                if all(c in rates for c in CURRENCIES):
                    return Fx(jod_per_unit=rates, fetched_at=_now(), source=name)
                log.warning("FX provider %s missing currencies", name)
            except Exception as exc:  # noqa: BLE001 - try next provider
                log.warning("FX provider %s failed: %s", name, exc)
    finally:
        if own:
            await client.aclose()
    return Fx(jod_per_unit=dict(FALLBACK_JOD_PER_UNIT), fetched_at=_now(), source="peg-fallback")


def to_jod(amount: float, currency: str, fx: Fx) -> float | None:
    rate = fx.jod_per_unit.get(currency.upper()) or FALLBACK_JOD_PER_UNIT.get(currency.upper())
    return None if rate is None else amount * rate


def threshold_in(currency: str, fx: Fx, min_jod: float = 5000.0) -> float | None:
    rate = fx.jod_per_unit.get(currency.upper()) or FALLBACK_JOD_PER_UNIT.get(currency.upper())
    return None if not rate else min_jod / rate


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()
