package com.gulfphysio.jobs.data.local

import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.PrimaryKey

/** One 2:00 PM briefing (or manual run) stored in the in-app message center. */
@Entity(
    tableName = "daily_reports",
    indices = [Index("reportDate"), Index(value = ["remoteId"], unique = true)],
)
data class DailyReportEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val remoteId: String,
    val reportDate: String,          // ISO yyyy-MM-dd, in UTC+3
    val generatedAtMillis: Long,
    val receivedAtMillis: Long,
    val trigger: String,             // ReportTrigger name
    val totalCount: Int,
    val newCount: Int,
    val countKw: Int,
    val countQa: Int,
    val countAe: Int,
    val countSa: Int,
    val countOm: Int,
    val countBh: Int = 0,
    val emailSent: Boolean,
    val isRead: Boolean = false,
    val jodPerUnit: Map<String, Double>,
)

@Entity(
    tableName = "jobs",
    foreignKeys = [
        ForeignKey(
            entity = DailyReportEntity::class,
            parentColumns = ["id"],
            childColumns = ["reportId"],
            onDelete = ForeignKey.CASCADE,
        ),
    ],
    indices = [Index("reportId"), Index("remoteId")],
)
data class JobEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val reportId: Long,
    val remoteId: String,
    val title: String,
    val titleAr: String?,
    val university: String,
    val universityAr: String?,
    val countryCode: String,
    val city: String?,
    val ranks: List<String>,
    val department: String?,
    val currency: String,
    val baseMonthly: Double?,
    val allowancesMonthly: Map<String, Double>,
    val totalMonthlyLocal: Double,
    val totalMonthlyJod: Double,
    val salaryEstimated: Boolean,
    val salaryNote: String?,
    val deadline: String?,
    val requirements: List<String>,
    val applyUrl: String,
    val source: String,
    val isNew: Boolean,
)

@Entity(tableName = "fx_rates")
data class FxRateEntity(
    @PrimaryKey val currency: String,
    val jodPerUnit: Double,
    val fetchedAtMillis: Long,
    val source: String,
)
