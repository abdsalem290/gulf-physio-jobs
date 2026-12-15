package com.gulfphysio.jobs.data.repository

import com.gulfphysio.jobs.data.local.DailyReportEntity
import com.gulfphysio.jobs.data.local.FxRateDao
import com.gulfphysio.jobs.data.local.FxRateEntity
import com.gulfphysio.jobs.data.local.JobEntity
import com.gulfphysio.jobs.data.local.ReportDao
import com.gulfphysio.jobs.data.local.toDomain
import com.gulfphysio.jobs.data.prefs.SettingsRepository
import com.gulfphysio.jobs.data.remote.GulfPhysioApi
import com.gulfphysio.jobs.data.remote.dto.DeviceRegistration
import com.gulfphysio.jobs.data.remote.dto.EmailSettingsDto
import com.gulfphysio.jobs.data.remote.dto.JobDto
import com.gulfphysio.jobs.data.remote.dto.ReportDto
import com.gulfphysio.jobs.data.remote.dto.TriggerRequest
import com.gulfphysio.jobs.domain.filter.AcademicRankClassifier
import com.gulfphysio.jobs.domain.model.AcademicRank
import com.gulfphysio.jobs.domain.model.DailyReport
import com.gulfphysio.jobs.domain.model.GulfCountry
import com.gulfphysio.jobs.domain.model.JobPosting
import com.gulfphysio.jobs.domain.model.ReportTrigger
import com.gulfphysio.jobs.domain.salary.JodSalaryConverter
import com.gulfphysio.jobs.scheduler.DailyReportScheduler
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import retrofit2.HttpException
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZonedDateTime
import javax.inject.Inject
import javax.inject.Singleton

data class SyncResult(val report: DailyReport, val alreadyStored: Boolean)

@Singleton
class JobRepository @Inject constructor(
    private val api: GulfPhysioApi,
    private val reportDao: ReportDao,
    private val fxRateDao: FxRateDao,
    private val settings: SettingsRepository,
) {
    // ---------- Reads (offline, from Room) ----------

    fun observeLatestReport(): Flow<DailyReport?> = reportDao.observeLatestReport().map { it?.toDomain() }

    fun observeReport(id: Long): Flow<DailyReport?> = reportDao.observeReport(id).map { it?.toDomain() }

    fun observeJobs(reportId: Long): Flow<List<JobPosting>> =
        reportDao.observeJobsForReport(reportId).map { list -> list.mapNotNull { it.toDomain() } }

    fun observeJob(jobId: Long): Flow<JobPosting?> = reportDao.observeJob(jobId).map { it?.toDomain() }

    fun observeUnreadCount(): Flow<Int> = reportDao.observeUnreadCount()

    fun observeConverter(): Flow<JodSalaryConverter> = fxRateDao.observeAll().map { rates ->
        JodSalaryConverter(rates.associate { it.currency to it.jodPerUnit })
    }

    /** Message-center search across report dates, universities, titles, countries and ranks (EN + AR). */
    fun searchReports(query: String): Flow<List<DailyReport>> {
        val q = query.trim()
        if (q.isEmpty()) return reportDao.observeReports().map { list -> list.map { it.toDomain() } }
        val countryCodes = COUNTRY_ALIASES.filter { (_, aliases) ->
            aliases.any { (q.length >= 3 && it.contains(q, ignoreCase = true)) || q.contains(it, ignoreCase = true) }
        }.keys.map { it.code }
        val rank = AcademicRankClassifier.classify(q).firstOrNull()?.name ?: "\u0000"
        return reportDao.searchReports(q, countryCodes, rank).map { list -> list.map { it.toDomain() } }
    }

    suspend fun markRead(reportId: Long) = reportDao.markRead(reportId)

    suspend fun hasScheduledReportFor(date: LocalDate): Boolean =
        reportDao.countScheduledReportsForDate(date.toString()) > 0

    // ---------- Network ----------

    /** Pulls the report the backend prepared for 2:00 PM and stores it as a message. */
    suspend fun syncLatestReport(trigger: ReportTrigger): Result<SyncResult> = runCatching {
        val dto = api.latestReport()
        store(dto, trigger)
    }

    /** "Trigger 2:00 PM Report & Email Now": full search + email to both recipients. */
    suspend fun triggerReportNow(sendEmail: Boolean = true): Result<SyncResult> = runCatching {
        val s = settings.settings.first()
        val dto = try {
            api.triggerReport(
                TriggerRequest(sendEmail = sendEmail && s.emailEnabled, sendPush = false,
                    recipients = s.recipients.ifEmpty { null }),
            )
        } catch (e: HttpException) {
            // Static (GitHub) mode has no live server: refresh with the latest published report instead.
            if (e.code() in STATIC_HOST_CODES) api.latestReport() else throw e
        }
        store(dto, ReportTrigger.MANUAL)
    }

    suspend fun pushEmailSettings(recipients: List<String>, enabled: Boolean): Result<Unit> = runCatching {
        api.updateEmailSettings(EmailSettingsDto(recipients = recipients, enabled = enabled))
        Unit
    }

    suspend fun registerDevice(token: String, locale: String): Result<Unit> = runCatching {
        val response = api.registerDevice(DeviceRegistration(token = token, locale = locale))
        check(response.isSuccessful) { "HTTP ${response.code()}" }
    }

    private suspend fun store(dto: ReportDto, trigger: ReportTrigger): SyncResult {
        reportDao.findByRemoteId(dto.id)?.let { existing ->
            return SyncResult(existing.toDomain(), alreadyStored = true)
        }
        val now = System.currentTimeMillis()

        // Keep the latest FX table locally for offline conversions.
        if (dto.fx.jodPerUnit.isNotEmpty()) {
            fxRateDao.upsertAll(dto.fx.jodPerUnit.map { (cur, rate) ->
                FxRateEntity(cur.uppercase(), rate, now, dto.fx.source)
            })
        }
        val converter = JodSalaryConverter(dto.fx.jodPerUnit)

        // Second, on-device gate: strict rank + 5,000 JOD floor.
        val jobs = dto.jobs.mapNotNull { it.toEntityOrNull(converter) }
            .map { it.copy(isNew = reportDao.countJobsWithRemoteId(it.remoteId) == 0) }

        val counts = jobs.groupingBy { it.countryCode }.eachCount()
        val entity = DailyReportEntity(
            remoteId = dto.id,
            reportDate = dto.reportDate,
            generatedAtMillis = parseInstantMillis(dto.generatedAt) ?: now,
            receivedAtMillis = now,
            trigger = trigger.name,
            totalCount = jobs.size,
            newCount = jobs.count { it.isNew },
            countKw = counts["KW"] ?: 0,
            countQa = counts["QA"] ?: 0,
            countAe = counts["AE"] ?: 0,
            countSa = counts["SA"] ?: 0,
            countOm = counts["OM"] ?: 0,
            countBh = counts["BH"] ?: 0,
            emailSent = dto.emailSent,
            jodPerUnit = converter.let { c ->
                (JodSalaryConverter.GULF_CURRENCIES + "USD").associateWith { c.rateFor(it) ?: 0.0 }
            },
        )
        val id = reportDao.insertReportWithJobs(entity, jobs)
        return SyncResult(entity.copy(id = id).toDomain(), alreadyStored = false)
    }

    private fun JobDto.toEntityOrNull(converter: JodSalaryConverter): JobEntity? {
        val country = GulfCountry.fromCode(country) ?: return null
        val ranks = ranks.mapNotNull { AcademicRank.fromApi(it) }.toSet()
            .ifEmpty { AcademicRankClassifier.classify("$title ${titleAr.orEmpty()}") }
        if (ranks.isEmpty()) return null

        val currency = salary.currency.ifBlank { country.currency }.uppercase()
        val totalLocal = salary.totalMonthly
            ?: ((salary.baseMonthly ?: 0.0) + salary.allowances.values.sum()).takeIf { it > 0 }
            ?: return null
        val totalJod = converter.toJod(totalLocal, currency) ?: totalMonthlyJod ?: return null
        // The 5,000 JOD minimum applies to stated salaries; adverts with no stated salary are kept and flagged.
        if (!salary.estimated && !converter.meetsThreshold(totalJod)) return null

        return JobEntity(
            reportId = 0,
            remoteId = id,
            title = title,
            titleAr = titleAr,
            university = university,
            universityAr = universityAr,
            countryCode = country.code,
            city = city,
            ranks = ranks.sortedBy { it.ordinal }.map { it.name },
            department = department,
            currency = currency,
            baseMonthly = salary.baseMonthly,
            allowancesMonthly = salary.allowances,
            totalMonthlyLocal = totalLocal,
            totalMonthlyJod = totalJod,
            salaryEstimated = salary.estimated,
            salaryNote = salary.note,
            deadline = deadline,
            requirements = requirements,
            applyUrl = applyUrl,
            source = source,
            isNew = true,
        )
    }

    private fun parseInstantMillis(value: String): Long? =
        runCatching { OffsetDateTime.parse(value).toInstant().toEpochMilli() }.getOrNull()
            ?: runCatching { ZonedDateTime.parse(value).toInstant().toEpochMilli() }.getOrNull()

    companion object {
        /** What raw.githubusercontent.com / GitHub Pages answer to a POST. */
        private val STATIC_HOST_CODES = setOf(400, 403, 404, 405)

        private val COUNTRY_ALIASES: Map<GulfCountry, List<String>> = mapOf(
            GulfCountry.KW to listOf("kuwait", "الكويت", "كويت"),
            GulfCountry.QA to listOf("qatar", "قطر", "doha", "الدوحة"),
            GulfCountry.AE to listOf("uae", "emirates", "الإمارات", "dubai", "abu dhabi", "دبي", "أبوظبي"),
            GulfCountry.SA to listOf("saudi", "ksa", "السعودية", "riyadh", "jeddah", "الرياض", "جدة"),
            GulfCountry.OM to listOf("oman", "عمان", "عُمان", "muscat", "مسقط"),
            GulfCountry.BH to listOf("bahrain", "البحرين", "manama", "المنامة"),
        )

        fun today(): LocalDate = LocalDate.now(DailyReportScheduler.REPORT_ZONE)
    }
}
