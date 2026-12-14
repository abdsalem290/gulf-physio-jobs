"""Oracle Recruiting Cloud career sites (e.g. Ajman University).

These sites render their job list with JavaScript, so the HTML page is empty. The page itself loads
the jobs from a public JSON endpoint; we read that endpoint instead.

sources.yaml entry:
  - name: Ajman University
    kind: oracle_hcm
    country: AE
    urls: ["https://<host>.fa.ocs.oraclecloud.com"]   # the career site's host
    site: CX_1001                                      # the siteNumber in the career site URL
"""
from __future__ import annotations

import asyncio
import logging
import re
from urllib.parse import quote

import httpx

from ..ranks import is_physiology
from .base import RawListing, SourceConfig, SourceUnavailable, page_text

log = logging.getLogger(__name__)

_ARABIC = re.compile(r"[؀-ۿ]")


class OracleHcmScraper:
    def __init__(self, cfg: SourceConfig, queries: list[str], client: httpx.AsyncClient, max_details: int = 25):
        self.cfg = cfg
        self.queries = [q for q in queries if not _ARABIC.search(q)]
        self.client = client
        self.max_details = max_details
        self.host = cfg.urls[0].rstrip("/")
        self.site = cfg.extra.get("site", "CX_1")

    async def _json(self, url: str) -> dict | None:
        try:
            r = await self.client.get(url, headers={"Accept": "application/json"})
            if r.status_code >= 400:
                log.info("%s: HTTP %s for %s", self.cfg.name, r.status_code, url)
                return None
            return r.json()
        except (httpx.HTTPError, ValueError) as exc:
            log.info("%s: %s for %s", self.cfg.name, exc.__class__.__name__, url)
            return None

    async def run(self) -> list[RawListing]:
        api = f"{self.host}/hcmRestApi/resources/latest"
        reqs: dict[str, dict] = {}
        pages_ok = 0
        for q in self.queries:
            url = (f"{api}/recruitingCEJobRequisitions?onlyData=true&expand=requisitionList"
                   f"&finder=findReqs;siteNumber={self.site},keyword={quote(q)},limit=50")
            data = await self._json(url)
            if data is None:
                continue
            pages_ok += 1
            for item in data.get("items", []):
                for req in item.get("requisitionList") or []:
                    if is_physiology(f"{req.get('Title', '')} {req.get('ShortDescriptionStr', '')}"):
                        reqs.setdefault(str(req["Id"]), req)
            await asyncio.sleep(0.5)
        if pages_ok == 0:
            raise SourceUnavailable(f"{self.cfg.name}: no page could be fetched")

        listings: list[RawListing] = []
        for rid, req in list(reqs.items())[: self.max_details]:
            body = req.get("ShortDescriptionStr") or ""
            detail = await self._json(
                f'{api}/recruitingCEJobRequisitionDetails?expand=all&onlyData=true'
                f'&finder=ById;Id="{rid}",siteNumber={self.site}'
            )
            for d in (detail or {}).get("items", []):
                parts = [d.get(k) or "" for k in ("ExternalDescriptionStr", "ExternalQualificationsStr",
                                                  "ExternalResponsibilitiesStr", "CorporateDescriptionStr")]
                body = "\n".join(page_text(p)[1] if "<" in p else p for p in parts if p) or body
            listings.append(RawListing(
                title=req.get("Title", ""),
                url=f"{self.host}/hcmUI/CandidateExperience/en/sites/{self.site}/job/{rid}",
                source=self.cfg.name,
                institution=self.cfg.name,
                location=req.get("PrimaryLocation") or "",
                body=body[:20000],
                country_hint=self.cfg.country or req.get("PrimaryLocationCountry"),
                posted=req.get("PostedDate"),
            ))
        log.info("%s: %d physiology requisitions", self.cfg.name, len(listings))
        return listings
