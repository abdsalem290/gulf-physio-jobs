package com.gulfphysio.jobs.data.local

import com.gulfphysio.jobs.domain.model.AcademicRank
import com.gulfphysio.jobs.domain.model.DailyReport
import com.gulfphysio.jobs.domain.model.GulfCountry
import com.gulfphysio.jobs.domain.model.JobPosting
import com.gulfphysio.jobs.domain.model.ReportTrigger
import com.gulfphysio.jobs.domain.model.SalaryBreakdown
import java.time.LocalDate

fun DailyReportEntity.toDomain(): DailyReport = DailyReport(
    id = id,
    remoteId = remoteId,
    reportDate = runCatching { LocalDate.parse(reportDate) }.getOrElse { LocalDate.now() },
    generatedAtMillis = generatedAtMillis,
    trigger = runCatching { ReportTrigger.valueOf(trigger) }.getOrDefault(ReportTrigger.SCHEDULED),
    totalCount = totalCount,
    newCount = newCount,
    countsByCountry = mapOf(
        GulfCountry.KW to countKw,
        GulfCountry.QA to countQa,
        GulfCountry.AE to countAe,
        GulfCountry.SA to countSa,
        GulfCountry.OM to countOm,
        GulfCountry.BH to countBh,
    ),
    emailSent = emailSent,
    isRead = isRead,
    jodPerUnit = jodPerUnit,
)

fun JobEntity.toDomain(): JobPosting? {
    val country = GulfCountry.fromCode(countryCode) ?: return null
    return JobPosting(
        id = id,
        reportId = reportId,
        remoteId = remoteId,
        title = title,
        titleAr = titleAr,
        university = university,
        universityAr = universityAr,
        country = country,
        city = city,
        ranks = ranks.mapNotNull { AcademicRank.fromApi(it) }.sortedBy { it.ordinal },
        department = department,
        salary = SalaryBreakdown(
            currency = currency,
            baseMonthly = baseMonthly,
            allowancesMonthly = allowancesMonthly,
            totalMonthlyLocal = totalMonthlyLocal,
            totalMonthlyJod = totalMonthlyJod,
            estimated = salaryEstimated,
            note = salaryNote,
        ),
        deadline = deadline?.let { runCatching { LocalDate.parse(it) }.getOrNull() },
        requirements = requirements,
        applyUrl = applyUrl,
        source = source,
        isNew = isNew,
    )
}
