import asyncio

from fastapi.testclient import TestClient

from app import email_report, main, pipeline, service
from app.scrapers.base import RawListing

LISTINGS = [
    RawListing(title="Assistant Professor of Medical Physiology", url="https://qu.edu.qa/job/1", source="Qatar University",
               institution="Qatar University", body="Doha, Qatar. Basic salary QAR 24,000 per month, housing allowance QAR 8,000 monthly.\nPhD required."),
    RawListing(title="Professor of Physiology", url="https://uaeu.ac.ae/job/2", source="UAEU",
               institution="United Arab Emirates University", body="Al Ain, UAE. AED 45,000 monthly package. Deadline: 2099-03-01"),
    RawListing(title="Lab Technician – Physiology", url="https://x/3", source="Bayt", institution="X University",
               body="Kuwait. KWD 600 per month"),
]


async def fake_crawl(settings, client):
    return LISTINGS, 3, []


def test_trigger_endpoint_builds_report_and_emails(monkeypatch, tmp_path):
    sent = {}

    async def fake_send(settings, recipients, subject, html, text):
        sent.update(recipients=recipients, subject=subject, html=html, text=text)

    async def fake_rates(client=None):
        from app.fx import FALLBACK_JOD_PER_UNIT
        from app.models import Fx
        return Fx(jod_per_unit=dict(FALLBACK_JOD_PER_UNIT), fetched_at="x", source="test")

    monkeypatch.setattr(pipeline, "crawl", fake_crawl)
    monkeypatch.setattr(pipeline, "fetch_rates", fake_rates)
    monkeypatch.setattr(service, "send_email", fake_send)

    client = TestClient(main.app)
    assert client.get("/api/reports/latest").status_code == 401
    h = {"X-Api-Key": "test-key"}
    r = client.post("/api/reports/trigger", json={"send_email": True}, headers=h)
    assert r.status_code == 200, r.text
    data = r.json()
    assert len(data["jobs"]) == 2 and data["email_sent"] is True
    assert data["jobs"][0]["total_monthly_jod"] >= data["jobs"][1]["total_monthly_jod"]
    assert sent["recipients"] == ["prof.one@example.edu", "prof.two@example.edu"]
    assert "Qatar University" in sent["html"] and "جامعة قطر" in sent["html"]
    assert "JOD" in sent["text"]

    # Email settings round-trip
    r = client.put("/api/settings/email", json={"recipients": ["a@b.edu", "a@b.edu", "c@d.edu"], "enabled": True}, headers=h)
    assert r.json()["recipients"] == ["a@b.edu", "c@d.edu"]


def test_email_render_bilingual():
    from app.fx import FALLBACK_JOD_PER_UNIT
    from app.models import Fx, Job, Report, Salary

    job = Job(id="1", title="Associate Professor of Physiology", university="Kuwait University", university_ar="جامعة الكويت",
              country="KW", ranks=["ASSOCIATE"], salary=Salary(currency="KWD", base_monthly=2000, allowances={"housing": 450},
              total_monthly=2450), total_monthly_jod=5657, deadline="2099-01-31", requirements=["PhD in Physiology"],
              apply_url="https://ku.edu.kw/apply", source="Kuwait University")
    rep = Report(id="r", report_date="2026-12-14", generated_at="2026-12-14T14:00:00+03:00",
                 fx=Fx(jod_per_unit=dict(FALLBACK_JOD_PER_UNIT), fetched_at="x", source="t"),
                 by_country={"KW": 1}, jobs=[job])
    html, text = email_report.render(rep)
    assert 'dir="rtl"' in html and "أستاذ مشارك" in html and "JOD 5,657" in html and "KWD 2,450" in html
    assert "https://ku.edu.kw/apply" in text and "31 Jan 2099" in text
