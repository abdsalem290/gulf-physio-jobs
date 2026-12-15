from app.config import Settings
from app.fx import FALLBACK_JOD_PER_UNIT, threshold_in
from app.models import Fx
from app.pipeline import evaluate
from app.ranks import ASSISTANT, ASSOCIATE, FULL, classify, is_physiology
from app.salary import SalaryScales, parse_salary
from app.scrapers.base import RawListing

FX = Fx(jod_per_unit=dict(FALLBACK_JOD_PER_UNIT), fetched_at="2026-12-14T00:00:00Z", source="test")
SETTINGS = Settings()
SCALES = SalaryScales.load(SETTINGS.salary_scales_file)


def test_thresholds_match_spec():
    assert abs(threshold_in("KWD", FX) - 2165) < 5
    assert abs(threshold_in("QAR", FX) - 25670) < 30
    assert abs(threshold_in("AED", FX) - 25900) < 30
    assert abs(threshold_in("SAR", FX) - 26450) < 30
    assert abs(threshold_in("OMR", FX) - 2715) < 5
    assert abs(threshold_in("BHD", FX) - 2652) < 5


def test_ranks_en_ar():
    assert classify("Assistant Professor of Physiology") == [ASSISTANT]
    assert classify("Assistant/Associate Professor - Medical Physiology") == [ASSISTANT, ASSOCIATE]
    assert classify("Professor and Chair, Department of Physiology") == [FULL]
    assert classify("أستاذ مشارك - علم وظائف الأعضاء") == [ASSOCIATE]
    assert classify("أستاذ في قسم الفسيولوجيا") == [FULL]
    assert classify("Postdoctoral Fellow in Physiology") == []
    assert classify("Lab Technician, Physiology") == []
    assert classify("Lecturer in Physiology") == []


def test_physiology_keywords():
    assert is_physiology("Department of Medical Physiology")
    assert is_physiology("قسم علم وظائف الأعضاء")
    assert not is_physiology("Department of Anatomy")
    assert not is_physiology("Plant physiology lab")


def test_salary_parsing_monthly_and_annual():
    s = parse_salary("Salary: KWD 1,800 - 2,200 per month plus housing allowance of KD 450 monthly and transportation KD 100", "KWD")
    assert s.base_monthly == 2000 and s.allowances == {"housing": 450, "transport": 100} and s.total_monthly == 2550
    s = parse_salary("AED 25,000 basic monthly, housing allowance AED 120,000 per annum", "AED")
    assert s.total_monthly == 35000
    s = parse_salary("الراتب الأساسي 22000 ريال سعودي شهريا وبدل سكن 6000 ريال سعودي", "SAR")
    assert s.currency == "SAR" and s.total_monthly == 28000


def _listing(title, body, inst="Kuwait University", country=None):
    return RawListing(title=title, url="https://example.edu/job/1", source="test", institution=inst,
                      body=body, country_hint=country)


def test_evaluate_includes_qualifying_job():
    job = evaluate(_listing(
        "Associate Professor of Physiology",
        "Faculty of Medicine, Kuwait University, Kuwait. Monthly salary KWD 2,000 plus housing allowance KWD 450.\n"
        "PhD in Physiology with strong publication record.\nApplication deadline: 31/01/2099",
    ), FX, SCALES, SETTINGS)
    assert job is not None
    assert job.country == "KW" and job.ranks == [ASSOCIATE]
    assert job.total_monthly_jod > 5000 and job.deadline == "2099-01-31"
    assert job.university_ar == "جامعة الكويت" and job.requirements


def test_evaluate_excludes_low_salary():
    job = evaluate(_listing(
        "Assistant Professor - Physiology", "Riyadh, Saudi Arabia. Salary SAR 18,000 per month.",
        inst="Some University"), FX, SCALES, SETTINGS)
    assert job is None


def test_evaluate_excludes_non_gcc_and_postdoc():
    assert evaluate(_listing("Assistant Professor of Physiology", "Amman, Jordan. JOD 2,000 monthly", inst="University of Jordan"),
                    FX, SCALES, SETTINGS) is None
    assert evaluate(_listing("Postdoctoral Researcher, Physiology", "Doha, Qatar. QAR 40,000 monthly", inst="Qatar University"),
                    FX, SCALES, SETTINGS) is None


def test_estimated_salary_flagged():
    job = evaluate(_listing("Professor of Physiology", "Muscat, Oman. Competitive tax-free package.",
                            inst="Sultan Qaboos University", country="OM"), FX, SCALES, SETTINGS)
    assert job is not None and job.salary.estimated and job.country == "OM"


def test_physiology_post_is_strict():
    from app.ranks import is_physiology_post
    # Sidebar / related-jobs mention only: rejected
    assert not is_physiology_post(
        "Psychology Professor, Tenured/Tenure Track, Open-Rank",
        "NYU Abu Dhabi seeks a psychologist.\nRelated jobs\nLecturer, Physiology - Some University",
    )
    assert not is_physiology_post("Professor of Computer Engineering", "Search jobs: physiology, anatomy")
    # Genuine posts: accepted
    assert is_physiology_post("Assistant Professor of Physiology", "")
    assert is_physiology_post("Faculty Positions - College of Medicine",
                              "The Department of Physiology invites applications for Associate Professor")
    assert is_physiology_post("Faculty vacancy", "Assistant Professor in Medical Physiology, College of Medicine")
    assert is_physiology_post("وظائف أعضاء هيئة التدريس", "يعلن قسم علم وظائف الأعضاء عن حاجته إلى أستاذ مشارك")


def test_unreachable_source_is_reported_failed():
    import asyncio

    import httpx

    from app.scrapers.base import GenericScraper, SourceConfig, SourceUnavailable

    def handler(request):
        return httpx.Response(403, text="blocked")

    async def go():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
            cfg = SourceConfig.from_dict({"name": "Blocked", "kind": "portal", "urls": ["https://example.org/jobs"]})
            await GenericScraper(cfg, ["physiology"], client).run()

    try:
        asyncio.run(go())
    except SourceUnavailable:
        return
    raise AssertionError("a source whose pages all fail must raise SourceUnavailable")


def test_gulf_only_skips_adverts_outside_the_gulf():
    import httpx

    from app.scrapers.base import GenericScraper, SourceConfig

    html = """<ul>
      <li><a href="/job/1/assistant-professor-physiology/">Assistant Professor of Physiology</a> University of Iowa, USA</li>
      <li><a href="/job/2/associate-professor-physiology/">Associate Professor of Physiology</a> Qatar University, Doha, Qatar</li>
    </ul>"""
    cfg = SourceConfig.from_dict({"name": "Board", "kind": "search", "urls": ["https://x.org/?q={q}"],
                                  "link_pattern": "/job/\\d+", "gulf_only": True})
    links = GenericScraper(cfg, ["physiology"], httpx.AsyncClient())._candidate_links(html, "https://x.org/")
    assert [h for h, _ in links] == ["https://x.org/job/2/associate-professor-physiology/"]


def test_oracle_hcm_reads_public_json():
    import asyncio

    import httpx

    from app.scrapers.base import SourceConfig
    from app.scrapers.oracle_hcm import OracleHcmScraper

    def handler(request):
        if "recruitingCEJobRequisitions" in str(request.url):
            return httpx.Response(200, json={"items": [{"requisitionList": [
                {"Id": "7", "Title": "Associate Professor of Physiology", "ShortDescriptionStr": "College of Medicine"},
                {"Id": "8", "Title": "Assistant Professor in Artificial Intelligence", "ShortDescriptionStr": "IT"},
            ]}]})
        return httpx.Response(200, json={"items": [{"ExternalDescriptionStr": "<p>Department of Physiology, Ajman, UAE</p>"}]})

    async def go():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
            cfg = SourceConfig.from_dict({"name": "Ajman University", "kind": "oracle_hcm", "country": "AE",
                                          "urls": ["https://h.example"], "site": "CX_1"})
            return await OracleHcmScraper(cfg, ["physiology"], client).run()

    out = asyncio.run(go())
    assert len(out) == 1 and out[0].url.endswith("/sites/CX_1/job/7") and "Ajman" in out[0].body


def test_unstated_salary_is_kept_but_low_stated_salary_is_dropped():
    from app import pipeline
    from app.config import Settings
    from app.models import Fx
    from app.salary import SalaryScales
    from app.scrapers.base import RawListing

    fx = Fx(jod_per_unit=dict(FALLBACK_JOD_PER_UNIT), fetched_at="x", source="t")
    settings = Settings()
    scales = SalaryScales.load(settings.salary_scales_file)
    no_salary = RawListing(title="Assistant Professor of Physiology", url="u1", source="Alfaisal University",
                           institution="Alfaisal University", body="Department of Physiology, Riyadh", country_hint="SA")
    low_salary = RawListing(title="Assistant Professor of Physiology", url="u2", source="X",
                            institution="X University", body="Riyadh, Saudi Arabia. Salary SAR 15,000 per month")
    job = pipeline.evaluate(no_salary, fx, scales, settings)
    assert job is not None and job.salary.estimated
    assert pipeline.evaluate(low_salary, fx, scales, settings) is None


def test_university_careers_page_is_found_from_home_page():
    import asyncio

    import httpx

    from app.scrapers.base import GenericScraper, SourceConfig

    pages = {
        "https://uni.example/": '<a href="/en/careers">Careers</a> <a href="/student/career-services">Career Services</a>'
                                '<a href="/faculty-of-medicine">Faculty of Medicine</a>',
        "https://uni.example/en/careers": '<ul><li><a href="/en/careers/42">Associate Professor of Physiology</a></li></ul>',
        "https://uni.example/en/careers/42": "<h1>Associate Professor of Physiology</h1><p>Department of Physiology, Muscat, Oman</p>",
    }

    def handler(request):
        html = pages.get(str(request.url))
        return httpx.Response(200, text=html) if html else httpx.Response(404)

    async def go():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
            cfg = SourceConfig.from_dict({"name": "Uni", "kind": "university", "country": "OM", "urls": ["https://uni.example/"]})
            return await GenericScraper(cfg, ["physiology"], client).run()

    out = asyncio.run(go())
    assert [l.url for l in out] == ["https://uni.example/en/careers/42"]


def test_bahrain_salary_and_country():
    from app.extract import detect_country

    s = parse_salary("Monthly salary BD 2,400 plus housing allowance BHD 500", "BHD")
    assert s.currency == "BHD" and s.total_monthly == 2900
    assert detect_country("Arabian Gulf University, Manama, Kingdom of Bahrain") == "BH"


def test_staff_directory_is_not_a_job():
    from app import pipeline
    from app.config import Settings
    from app.models import Fx
    from app.salary import SalaryScales
    from app.scrapers.base import RawListing

    fx = Fx(jod_per_unit=dict(FALLBACK_JOD_PER_UNIT), fetched_at="x", source="t")
    settings = Settings()
    listing = RawListing(title="Research Faculty Directory | RCSI Medical University of Bahrain", url="u", source="RCSI",
                         institution="RCSI Medical University of Bahrain", country_hint="BH",
                         body="Professor of Physiology, Department of Physiology, Busaiteen, Bahrain")
    assert pipeline.evaluate(listing, fx, SalaryScales.load(settings.salary_scales_file), settings) is None
