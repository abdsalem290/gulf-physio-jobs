"""Generic, config-driven crawler for job aggregators and university career portals."""
from __future__ import annotations

import asyncio
import logging
import re
from dataclasses import dataclass, field
from urllib.parse import quote, quote_plus, urljoin, urlparse

import httpx
from bs4 import BeautifulSoup

from ..extract import detect_country
from ..ranks import classify, is_physiology

log = logging.getLogger(__name__)


class SourceUnavailable(RuntimeError):
    """Raised when none of a source's list pages could be fetched."""


@dataclass
class RawListing:
    title: str
    url: str
    source: str
    institution: str = ""
    location: str = ""
    body: str = ""
    country_hint: str | None = None
    posted: str | None = None


@dataclass
class SourceConfig:
    name: str
    kind: str
    urls: list[str]
    country: str | None = None
    link_pattern: str | None = None
    english_only: bool = False
    slug_queries: bool = False
    gulf_only: bool = False
    extra: dict = field(default_factory=dict)

    @classmethod
    def from_dict(cls, d: dict) -> "SourceConfig":
        known = {k: d.get(k) for k in ("name", "kind", "urls", "country", "link_pattern")}
        return cls(
            **known,
            english_only=bool(d.get("english_only")),
            slug_queries=bool(d.get("slug_queries")),
            gulf_only=bool(d.get("gulf_only")),
            extra={k: v for k, v in d.items() if k not in cls.__dataclass_fields__},
        )


_RANK_OR_PHYSIO = re.compile(r"physiolog|professor|faculty|أستاذ|استاذ|وظائف الأعضاء|فسيولوجيا|الفيزيولوجيا", re.I)
_ARABIC = re.compile(r"[؀-ۿ]")
_CAREERS = re.compile(
    r"\b(?:careers?|jobs?|vacanc(?:y|ies)|employment|recruitment|work\s+(?:with|at)\s+us|join\s+(?:us|our)|"
    r"faculty\s+(?:positions|openings|recruitment)|academic\s+(?:positions|vacancies|jobs))\b|"
    r"وظائف|الوظائف|التوظيف|توظيف|فرص\s*(?:العمل|عمل|وظيفية)|الشواغر|التعاقد|انضم\s+إلينا",
    re.I,
)
_CAREERS_URL = re.compile(r"career|/jobs?\b|^jobs?\.|vacanc|recruit|employment|work-at|join-us|oraclecloud|successfactors|"
                          r"myworkday|taleo|odoo\.com|careers-page|trakstar|bamboohr", re.I)
_COMMON_CAREERS_PATHS = ("/en/careers", "/careers", "/en/jobs", "/jobs", "/en/vacancies", "/vacancies", "/en/employment",
                         "/employment")
# Student career services, social networks and the job boards that refuse bots are not careers pages.
_NOT_CAREERS = re.compile(
    r"career[\s-]*(?:services?|cent(?:er|re)|guidance|counsel|development|fair|day|advis)|student|alumni|internship|"
    r"graduate[\s-]*employ|outcomes|employability|careers?fair|entrepreneur|training|/news/|/events?/|jadarat\.sa|"
    r"linkedin\.|facebook\.|twitter\.|x\.com/|instagram\.|youtube\.|bayt\.|gulftalent\.|indeed\.|"
    r"mailto:|\.pdf$",
    re.I,
)


def page_text(html: str) -> tuple[str, str]:
    """Return (title, visible text) of an HTML page."""
    soup = BeautifulSoup(html, "lxml")
    for tag in soup(["script", "style", "noscript", "svg", "header", "footer", "nav"]):
        tag.decompose()
    h1 = soup.find("h1")
    title = (h1.get_text(" ", strip=True) if h1 else "") or (soup.title.get_text(strip=True) if soup.title else "")
    text = soup.get_text("\n", strip=True)
    return title, text


class GenericScraper:
    def __init__(self, cfg: SourceConfig, queries: list[str], client: httpx.AsyncClient, max_details: int = 25):
        self.cfg = cfg
        self.queries = queries
        self.client = client
        self.max_details = max_details
        self._link_re = re.compile(cfg.link_pattern) if cfg.link_pattern else None
        self.home_reached = False

    def _search_urls(self) -> list[str]:
        if self.cfg.kind != "search":
            return list(self.cfg.urls)
        urls: list[str] = []
        for q in self.queries:
            if self.cfg.english_only and _ARABIC.search(q):
                continue
            qq = re.sub(r"\s+", "-", q.lower()) if self.cfg.slug_queries else quote_plus(q)
            urls += [u.replace("{q}", qq if self.cfg.slug_queries else qq) for u in self.cfg.urls]
        return list(dict.fromkeys(urls))

    async def _get(self, url: str, attempts: int = 3) -> str | None:
        for attempt in range(1, attempts + 1):
            try:
                r = await self.client.get(url, follow_redirects=True)
                if r.status_code >= 400:
                    log.info("%s: HTTP %s for %s", self.cfg.name, r.status_code, url)
                    return None
                return r.text
            except (httpx.TimeoutException, httpx.ConnectError) as exc:
                # Some university sites are slow or drop the first connection: try again shortly.
                log.info("%s: %s for %s (attempt %d/%d)", self.cfg.name, exc.__class__.__name__, url, attempt, attempts)
                if attempt < attempts:
                    await asyncio.sleep(5 * attempt)
            except httpx.HTTPError as exc:
                log.info("%s: %s for %s", self.cfg.name, exc.__class__.__name__, url)
                return None
        return None

    async def _discover_career_pages(self) -> list[str]:
        """University home page → its careers / jobs pages (so a moved careers URL is found again)."""
        pages: list[str] = list(self.cfg.extra.get("careers") or [])
        self.home_reached = False
        for home in self.cfg.urls:
            html = await self._get(home)
            if not html:
                continue
            self.home_reached = True
            soup = BeautifulSoup(html, "lxml")
            for a in soup.find_all("a", href=True):
                href = urljoin(home, a["href"]).split("#")[0]
                text = a.get_text(" ", strip=True)
                if not href.startswith("http") or _NOT_CAREERS.search(f"{href} {text}"):
                    continue
                if _CAREERS.search(text) or _CAREERS_URL.search(urlparse(href).path + " " + urlparse(href).netloc):
                    pages.append(href)
        if self.home_reached and not pages:
            # Menus built by JavaScript hide the link: try the usual careers addresses.
            for home in self.cfg.urls:
                root = f"{urlparse(home).scheme}://{urlparse(home).netloc}"
                for path in _COMMON_CAREERS_PATHS:
                    try:
                        r = await self.client.get(root + path, follow_redirects=True)
                    except httpx.HTTPError:
                        continue
                    if r.status_code < 400 and urlparse(str(r.url)).path.strip("/") and _CAREERS.search(r.text[:200000]):
                        pages.append(str(r.url))
                        break
        # Known careers pages first, then up to 6 careers links found on the home page.
        pages = list(dict.fromkeys(pages))[:8]
        log.info("%s: careers pages %s", self.cfg.name, pages)
        return pages

    def _candidate_links(self, html: str, base_url: str) -> list[tuple[str, str]]:
        soup = BeautifulSoup(html, "lxml")
        host = urlparse(base_url).netloc
        seen: dict[str, str] = {}
        for a in soup.find_all("a", href=True):
            href = urljoin(base_url, a["href"]).split("#")[0]
            if not href.startswith("http"):
                continue
            text = a.get_text(" ", strip=True)
            # Include the surrounding card text: aggregator links often show only the title.
            card = a.find_parent(["li", "article", "tr", "div"])
            context = card.get_text(" ", strip=True)[:400] if card else text
            if self._link_re is not None:
                if not self._link_re.search(href):
                    continue
            elif urlparse(href).netloc and urlparse(href).netloc != host and "career" not in href and "job" not in href:
                continue
            if self.cfg.gulf_only and detect_country(text, context) is None:
                # Worldwide job boards: only follow adverts whose card names a Gulf country or city.
                continue
            if _RANK_OR_PHYSIO.search(f"{text} {context} {href}") and href not in seen:
                seen[href] = text or context[:120]
        return list(seen.items())

    async def run(self) -> list[RawListing]:
        listings: list[RawListing] = []
        links: dict[str, str] = {}
        pages_ok = 0
        list_urls = await self._discover_career_pages() if self.cfg.kind == "university" else self._search_urls()
        if self.cfg.kind == "university" and not list_urls:
            why = "no careers page found on the site" if self.home_reached else "home page unreachable"
            raise SourceUnavailable(f"{self.cfg.name}: {why}")
        for url in list_urls:
            html = await self._get(url)
            if not html:
                continue
            pages_ok += 1
            page_links = self._candidate_links(html, url)
            for href, text in page_links:
                links.setdefault(href, text)
            if self.cfg.kind in ("portal", "university") and not any(is_physiology(t) for _, t in page_links):
                # Some portals list vacancies inline without detail pages. (Skipped when the page links to
                # a physiology advert, so the index page itself is not reported as a job.)
                title, text = page_text(html)
                if is_physiology(text) and classify(text):
                    listings.append(RawListing(title=title, url=url, source=self.cfg.name,
                                               institution=self.cfg.name, body=text,
                                               country_hint=self.cfg.country))
            await asyncio.sleep(0.5)  # be polite

        if pages_ok == 0:
            # Every list page failed (blocked, moved or timed out): report the source as failed.
            raise SourceUnavailable(f"{self.cfg.name}: no page could be fetched")

        # Physiology in the link text first, then other faculty links.
        ordered = sorted(links.items(), key=lambda kv: 0 if is_physiology(kv[1]) else 1)
        sem = asyncio.Semaphore(4)

        async def fetch(href: str, link_text: str) -> RawListing | None:
            async with sem:
                html = await self._get(href)
            if not html:
                return None
            title, text = page_text(html)
            if not is_physiology(f"{title}\n{text}"):
                return None
            return RawListing(
                title=title or link_text,
                url=href,
                source=self.cfg.name,
                institution=self.cfg.name if self.cfg.kind == "portal" else _guess_institution(text),
                body=text[:20000],
                country_hint=self.cfg.country,
            )

        results = await asyncio.gather(*(fetch(h, t) for h, t in ordered[: self.max_details]))
        listings += [r for r in results if r]
        log.info("%s: %d candidate links, %d physiology listings", self.cfg.name, len(links), len(listings))
        return listings


_INSTITUTION = re.compile(
    r"((?:[A-Z][\w'&.-]+\s+){0,6}(?:University|College|Institute|School of Medicine|Medical College)(?:\s+(?:of|for)\s+(?:[A-Z][\w'&.-]+\s?){1,6})?)"
)


def _guess_institution(text: str) -> str:
    m = _INSTITUTION.search(text or "")
    return m.group(1).strip() if m else ""
