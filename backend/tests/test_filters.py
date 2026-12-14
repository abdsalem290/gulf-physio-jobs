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
