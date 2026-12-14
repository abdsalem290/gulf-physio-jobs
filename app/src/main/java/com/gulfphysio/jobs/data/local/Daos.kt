package com.gulfphysio.jobs.data.local

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Transaction
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow

@Dao
abstract class ReportDao {

    @Insert(onConflict = OnConflictStrategy.ABORT)
    abstract suspend fun insertReport(report: DailyReportEntity): Long

    @Insert
    abstract suspend fun insertJobs(jobs: List<JobEntity>)

    @Transaction
    open suspend fun insertReportWithJobs(report: DailyReportEntity, jobs: List<JobEntity>): Long {
        val id = insertReport(report)
        insertJobs(jobs.map { it.copy(reportId = id) })
        return id
    }

    @Query("SELECT * FROM daily_reports WHERE remoteId = :remoteId LIMIT 1")
    abstract suspend fun findByRemoteId(remoteId: String): DailyReportEntity?

    @Query("SELECT * FROM daily_reports WHERE id = :id")
    abstract suspend fun getReport(id: Long): DailyReportEntity?

    @Query("SELECT * FROM daily_reports ORDER BY generatedAtMillis DESC")
    abstract fun observeReports(): Flow<List<DailyReportEntity>>

    @Query(
        """
        SELECT DISTINCT r.* FROM daily_reports r
        LEFT JOIN jobs j ON j.reportId = r.id
        WHERE r.reportDate LIKE '%' || :q || '%'
           OR j.title LIKE '%' || :q || '%'
           OR j.titleAr LIKE '%' || :q || '%'
           OR j.university LIKE '%' || :q || '%'
           OR j.universityAr LIKE '%' || :q || '%'
           OR j.city LIKE '%' || :q || '%'
           OR j.department LIKE '%' || :q || '%'
           OR j.countryCode IN (:countryCodes)
           OR j.ranks LIKE '%' || :rankKey || '%'
        ORDER BY r.generatedAtMillis DESC
        """,
    )
    abstract fun searchReports(q: String, countryCodes: List<String>, rankKey: String): Flow<List<DailyReportEntity>>

    @Query("SELECT * FROM daily_reports ORDER BY generatedAtMillis DESC LIMIT 1")
    abstract fun observeLatestReport(): Flow<DailyReportEntity?>

    @Query("SELECT * FROM daily_reports WHERE id = :id")
    abstract fun observeReport(id: Long): Flow<DailyReportEntity?>

    @Query("SELECT * FROM jobs WHERE reportId = :reportId ORDER BY totalMonthlyJod DESC")
    abstract fun observeJobsForReport(reportId: Long): Flow<List<JobEntity>>

    @Query("SELECT * FROM jobs WHERE id = :id")
    abstract fun observeJob(id: Long): Flow<JobEntity?>

    @Query("SELECT COUNT(*) FROM jobs WHERE remoteId = :remoteId")
    abstract suspend fun countJobsWithRemoteId(remoteId: String): Int

    @Query("SELECT COUNT(*) FROM daily_reports WHERE reportDate = :date AND trigger IN ('SCHEDULED', 'PUSH', 'BACKUP')")
    abstract suspend fun countScheduledReportsForDate(date: String): Int

    @Query("UPDATE daily_reports SET isRead = 1 WHERE id = :id")
    abstract suspend fun markRead(id: Long)

    @Query("SELECT COUNT(*) FROM daily_reports WHERE isRead = 0")
    abstract fun observeUnreadCount(): Flow<Int>
}

@Dao
interface FxRateDao {
    @Upsert
    suspend fun upsertAll(rates: List<FxRateEntity>)

    @Query("SELECT * FROM fx_rates")
    suspend fun getAll(): List<FxRateEntity>

    @Query("SELECT * FROM fx_rates")
    fun observeAll(): Flow<List<FxRateEntity>>
}
