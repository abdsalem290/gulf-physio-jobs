package com.gulfphysio.jobs.data.remote.dto

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class FxDto(
    val base: String = "JOD",
    @SerialName("jod_per_unit") val jodPerUnit: Map<String, Double> = emptyMap(),
    @SerialName("fetched_at") val fetchedAt: String? = null,
    val source: String = "",
)

@Serializable
data class SalaryDto(
    val currency: String,
    @SerialName("base_monthly") val baseMonthly: Double? = null,
    val allowances: Map<String, Double> = emptyMap(),
    @SerialName("total_monthly") val totalMonthly: Double? = null,
    val estimated: Boolean = false,
    val note: String? = null,
)

@Serializable
data class JobDto(
    val id: String,
    val title: String,
    @SerialName("title_ar") val titleAr: String? = null,
    val university: String,
    @SerialName("university_ar") val universityAr: String? = null,
    val country: String,
    val city: String? = null,
    val ranks: List<String> = emptyList(),
    val department: String? = null,
    val salary: SalaryDto,
    @SerialName("total_monthly_jod") val totalMonthlyJod: Double? = null,
    val deadline: String? = null,
    val requirements: List<String> = emptyList(),
    @SerialName("apply_url") val applyUrl: String,
    val source: String,
    @SerialName("posted_date") val postedDate: String? = null,
)

@Serializable
data class ReportDto(
    val id: String,
    @SerialName("report_date") val reportDate: String,
    @SerialName("generated_at") val generatedAt: String,
    val fx: FxDto = FxDto(),
    @SerialName("by_country") val byCountry: Map<String, Int> = emptyMap(),
    val jobs: List<JobDto> = emptyList(),
    @SerialName("email_sent") val emailSent: Boolean = false,
)

@Serializable
data class TriggerRequest(
    @SerialName("send_email") val sendEmail: Boolean = true,
    @SerialName("send_push") val sendPush: Boolean = false,
    val recipients: List<String>? = null,
)

@Serializable
data class DeviceRegistration(
    val token: String,
    val locale: String,
    val platform: String = "android",
)

@Serializable
data class EmailSettingsDto(
    val recipients: List<String>,
    val enabled: Boolean = true,
    @SerialName("send_time") val sendTime: String = "14:00",
    val timezone: String = "Asia/Amman",
)
