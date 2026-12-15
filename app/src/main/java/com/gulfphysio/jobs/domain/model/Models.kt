package com.gulfphysio.jobs.domain.model

import java.time.LocalDate

/** The six Gulf (GCC) countries covered by the search, with their local currency. */
enum class GulfCountry(val code: String, val currency: String, val flag: String) {
    KW("KW", "KWD", "🇰🇼"),
    QA("QA", "QAR", "🇶🇦"),
    AE("AE", "AED", "🇦🇪"),
    SA("SA", "SAR", "🇸🇦"),
    OM("OM", "OMR", "🇴🇲"),
    BH("BH", "BHD", "🇧🇭");

    companion object {
        fun fromCode(code: String?): GulfCountry? =
            entries.firstOrNull { it.code.equals(code?.trim(), ignoreCase = true) }
    }
}

/** Only these three faculty ranks are ever shown. */
enum class AcademicRank {
    ASSISTANT, ASSOCIATE, FULL;

    companion object {
        fun fromApi(value: String?): AcademicRank? = when (value?.trim()?.uppercase()) {
            "ASSISTANT", "ASSISTANT_PROFESSOR" -> ASSISTANT
            "ASSOCIATE", "ASSOCIATE_PROFESSOR" -> ASSOCIATE
            "FULL", "PROFESSOR", "FULL_PROFESSOR" -> FULL
            else -> null
        }
    }
}

enum class ReportTrigger { SCHEDULED, PUSH, BACKUP, MANUAL, REFRESH }

data class SalaryBreakdown(
    val currency: String,
    val baseMonthly: Double?,
    /** keys: housing, transport, academic, other */
    val allowancesMonthly: Map<String, Double>,
    val totalMonthlyLocal: Double,
    val totalMonthlyJod: Double,
    val estimated: Boolean,
    val note: String?,
)

data class JobPosting(
    val id: Long,
    val reportId: Long,
    val remoteId: String,
    val title: String,
    val titleAr: String?,
    val university: String,
    val universityAr: String?,
    val country: GulfCountry,
    val city: String?,
    val ranks: List<AcademicRank>,
    val department: String?,
    val salary: SalaryBreakdown,
    val deadline: LocalDate?,
    val requirements: List<String>,
    val applyUrl: String,
    val source: String,
    val isNew: Boolean,
)

data class DailyReport(
    val id: Long,
    val remoteId: String,
    val reportDate: LocalDate,
    val generatedAtMillis: Long,
    val trigger: ReportTrigger,
    val totalCount: Int,
    val newCount: Int,
    val countsByCountry: Map<GulfCountry, Int>,
    val emailSent: Boolean,
    val isRead: Boolean,
    val jodPerUnit: Map<String, Double>,
)
