"""Daily search pipeline: crawl → physiology filter → strict rank filter → salary → JOD ≥ 5,000 → report."""
from __future__ import annotations

import asyncio
import hashlib
import logging
import re
from datetime import datetime
from zoneinfo import ZoneInfo

import httpx
import yaml

from . import extract
from .config import Settings
from .fx import fetch_rates, to_jod
from .models import Fx, Job, Report
from .ranks import classify, is_physiology, is_physiology_post
from .salary import SalaryScales, parse_salary
from .scrapers.base import GenericScraper, RawListing, SourceConfig
from .scrapers.manual import load_manual
from .scrapers.oracle_hcm import OracleHcmScraper
from .storage import Storage

log = logging.getLogger(__name__)

COUNTRY_CURRENCY = {"KW": "KWD", "QA": "QAR", "AE": "AED", "SA": "SAR", "OM": "OMR", "BH": "BHD"}
GCC = tuple(COUNTRY_CURRENCY)


def job_id(listing: RawListing) -> str:
    key = re.sub(r"\W+", " ", f"{listing.institution} {listing.title}".lower()).strip() or listing.url
    return hashlib.sha1(key.encode()).hexdigest()[:16]


def evaluate(listing: RawListing, fx: Fx, scales: SalaryScales, settings: Settings) -> Job | None:
    """Apply every filter to one listing; return a Job or None if it is excluded."""
    def skip(reason: str) -> None:
        log.info("excluded (%s): %s | %s", reason, listing.title[:90], listing.url)
        return None

    if _NOT_AN_ADVERT.search(listing.title or ""):
        return skip("page is not a job advert")
    if not is_physiology_post(listing.title, listing.body):
        return skip("not a physiology post")
    # Rank must be in the title (or, failing that, in the first lines of the advert).
    ranks = classify(listing.title) or classify("\n".join(listing.body.splitlines()[:15]))
    if not ranks:
        return skip("rank not Assistant/Associate/Full Professor")

    country = extract.detect_country(listing.location, listing.institution, listing.title, listing.body[:3000],
                                     default=listing.country_hint)
    if country not in GCC:
        return skip(f"country {country}")

    salary = parse_salary(listing.body, COUNTRY_CURRENCY[country])
    if salary is None:
        if settings.unknown_salary_policy != "estimate":
            return skip("salary not stated")
        salary = scales.estimate(country, listing.institution, ranks)
        if salary is None:
            return skip("salary not stated, no estimate")

    total_jod = to_jod(salary.total_monthly or 0.0, salary.currency, fx)
    if total_jod is None:
        return skip("currency could not be converted")
    # The 5,000 JOD minimum applies to stated salaries. An advert that states no salary is kept and
    # flagged "salary not stated" (the user's choice, 2026-12-14), since the estimate is only a guess.
    if not salary.estimated and total_jod < settings.min_monthly_jod:
        est = " (estimated)" if salary.estimated else ""
        return skip(f"salary {total_jod or 0:,.0f} JOD{est} < {settings.min_monthly_jod:,.0f}")

    deadline = extract.detect_deadline(listing.body)
    university = listing.institution or "—"
    return Job(
        id=job_id(listing),
        title=listing.title.strip()[:200],
        title_ar=extract.arabic_title(ranks, listing.title),
        university=university,
        university_ar=extract.university_ar(university),
        country=country,
        city=extract.detect_city(f"{listing.location} {listing.body[:3000]}"),
        ranks=ranks,
        department="Physiology",
        salary=salary,
        total_monthly_jod=round(total_jod, 2),
        deadline=deadline,
        requirements=extract.extract_requirements(listing.body),
        apply_url=listing.url,
        source=listing.source,
        posted_date=listing.posted,
    )


# Staff directories, publication lists and news pages mention physiology and professors but are not adverts.
_NOT_AN_ADVERT = re.compile(
    r"\bdirectory\b|\bour\s+(?:people|faculty|staff|team)\b|\bprofiles?\b|\bpublications?\b|\bnews\b|"
    r"\bevents?\b|\bresearch\s+(?:centre|center|groups?)\b|\babout\s+us\b|\bcitations?\b|دليل|الأخبار",
    re.I,
)

SCRAPERS = {"oracle_hcm": OracleHcmScraper}


def load_sources(path: str) -> tuple[list[str], list[SourceConfig]]:
    with open(path, encoding="utf-8") as f:
        cfg = yaml.safe_load(f)
    return cfg.get("queries", ["physiology"]), [SourceConfig.from_dict(s) for s in cfg.get("sources", [])]


async def crawl(settings: Settings, client: httpx.AsyncClient) -> tuple[list[RawListing], int, list[str]]:
    queries, sources = load_sources(settings.sources_file)
    failed: list[str] = []

    limit = asyncio.Semaphore(10)  # at most 10 sites crawled at once

    async def run(cfg: SourceConfig) -> list[RawListing]:
        # A university's careers pages rarely hold more than a few faculty adverts.
        details = min(settings.max_detail_pages_per_source, 15) if cfg.kind == "university" else settings.max_detail_pages_per_source
        try:
            async with limit:
                return await asyncio.wait_for(
                    SCRAPERS.get(cfg.kind, GenericScraper)(cfg, queries, client, details).run(), timeout=240,
                )
        except Exception as exc:  # noqa: BLE001 - one broken source must not stop the report
            log.warning("source %s failed: %s", cfg.name, exc)
            failed.append(cfg.name)
            return []

    batches = await asyncio.gather(*(run(s) for s in sources))
    listings = [l for b in batches for l in b] + load_manual(settings.manual_listings_file)
    return listings, len(sources), failed


async def build_report(settings: Settings, storage: Storage, kind: str = "scheduled",
                       listings: list[RawListing] | None = None) -> Report:
    tz = ZoneInfo(settings.timezone)
    now = datetime.now(tz)
    async with httpx.AsyncClient(timeout=30, headers={"User-Agent": settings.user_agent,
                                                      "Accept-Language": "en,ar;q=0.8"}) as client:
        fx = await fetch_rates(client)
        checked, failed = 0, []
        if listings is None:
            listings, checked, failed = await crawl(settings, client)

    scales = SalaryScales.load(settings.salary_scales_file)
    jobs: dict[str, Job] = {}
    for listing in listings:
        try:
            job = evaluate(listing, fx, scales, settings)
        except Exception as exc:  # noqa: BLE001
            log.warning("could not evaluate %s: %s", listing.url, exc)
            continue
        if job and (job.id not in jobs or not job.salary.estimated):
            jobs[job.id] = job

    # Stated salaries first (highest first), then adverts with no stated salary.
    ranked = sorted(jobs.values(), key=lambda j: (j.salary.estimated, -j.total_monthly_jod, j.country))
    storage.first_seen([j.id for j in ranked])
    by_country = {c: sum(1 for j in ranked if j.country == c) for c in GCC}
    report = Report(
        id=f"{now:%Y%m%d}-{kind}-{now:%H%M%S}",
        report_date=now.date().isoformat(),
        generated_at=now.isoformat(),
        fx=fx,
        by_country=by_country,
        jobs=ranked,
        sources_checked=checked,
        sources_failed=failed,
    )
    storage.save_report(report, kind)
    log.info("report %s: %d jobs from %d listings", report.id, len(ranked), len(listings))
    return report
