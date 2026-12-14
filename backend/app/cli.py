"""Command line: python -m app.cli prepare | dispatch | trigger [--no-email] | preview out.html | publish DIR"""
from __future__ import annotations

import argparse
import asyncio
import logging
from pathlib import Path

from . import email_report
from .config import get_settings
from .service import ReportService
from .storage import Storage


def main() -> None:
    p = argparse.ArgumentParser(prog="gulfphysio")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("prepare", help="crawl sources and store today's report")
    sub.add_parser("dispatch", help="2:00 PM job: email + push today's report (idempotent)")
    t = sub.add_parser("trigger", help="crawl now and email immediately")
    t.add_argument("--no-email", action="store_true")
    pv = sub.add_parser("preview", help="write the latest report's HTML email to a file")
    pv.add_argument("out")
    pb = sub.add_parser("publish", help="write the latest report as static JSON the app can read (GitHub mode)")
    pb.add_argument("out_dir")
    args = p.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)

    s = get_settings()
    storage = Storage(s.database_path)
    svc = ReportService(s, storage)
    if args.cmd == "prepare":
        r = asyncio.run(svc.prepare())
    elif args.cmd == "dispatch":
        r = asyncio.run(svc.dispatch_daily())
    elif args.cmd == "trigger":
        r = asyncio.run(svc.trigger_now(not args.no_email, False, None))
    elif args.cmd == "publish":
        r = storage.latest_report()
        if r is None:
            raise SystemExit("No report stored yet; run `prepare` first.")
        publish_static(Path(args.out_dir), r)
    else:
        r = storage.latest_report()
        if r is None:
            raise SystemExit("No report stored yet; run `prepare` first.")
        Path(args.out).write_text(email_report.render(r, s.min_monthly_jod)[0], encoding="utf-8")
    print(f"{r.id}: {len(r.jobs)} jobs, email_sent={r.email_sent}, failed sources={r.sources_failed}")


def publish_static(out: Path, report) -> None:
    """Mirror the GET endpoints the app uses as plain files: DIR/api/reports/latest, DIR/api/fx,
    DIR/api/settings/email. Point the app's server URL at DIR (e.g. a raw.githubusercontent.com URL).
    Recipients are never written here, because these files are public."""
    import json

    api = out / "api"
    (api / "reports").mkdir(parents=True, exist_ok=True)
    (api / "settings").mkdir(parents=True, exist_ok=True)
    (api / "reports" / "latest").write_text(report.model_dump_json(), encoding="utf-8")
    (api / "fx").write_text(report.fx.model_dump_json(), encoding="utf-8")
    (api / "settings" / "email").write_text(json.dumps({"recipients": [], "enabled": True, "send_time": "14:00",
                                                        "timezone": "Asia/Amman"}), encoding="utf-8")


if __name__ == "__main__":
    main()
