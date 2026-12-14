"""Listings added by hand in data/manual_listings.yaml (e.g. from a colleague or an email alert)."""
from __future__ import annotations

from pathlib import Path

import yaml

from .base import RawListing


def load_manual(path: str) -> list[RawListing]:
    p = Path(path)
    if not p.exists():
        return []
    items = yaml.safe_load(p.read_text(encoding="utf-8")) or []
    out = []
    for it in items:
        body = "\n".join(str(it.get(k, "")) for k in ("salary", "deadline", "requirements", "description"))
        out.append(
            RawListing(
                title=it["title"],
                url=it["url"],
                source=it.get("source", "Manual"),
                institution=it.get("university", ""),
                location=it.get("location", ""),
                body=body,
                country_hint=it.get("country"),
            )
        )
    return out
