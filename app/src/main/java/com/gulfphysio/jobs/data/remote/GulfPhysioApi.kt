package com.gulfphysio.jobs.data.remote

import com.gulfphysio.jobs.data.remote.dto.DeviceRegistration
import com.gulfphysio.jobs.data.remote.dto.EmailSettingsDto
import com.gulfphysio.jobs.data.remote.dto.FxDto
import com.gulfphysio.jobs.data.remote.dto.ReportDto
import com.gulfphysio.jobs.data.remote.dto.TriggerRequest
import retrofit2.Response
import retrofit2.http.Body
import retrofit2.http.GET
import retrofit2.http.POST
import retrofit2.http.PUT

interface GulfPhysioApi {
    /** Report prepared by the backend's daily 2:00 PM (UTC+3) cron. */
    @GET("api/reports/latest")
    suspend fun latestReport(): ReportDto

    /** Runs a full search now and (optionally) emails both recipients immediately. */
    @POST("api/reports/trigger")
    suspend fun triggerReport(@Body body: TriggerRequest): ReportDto

    @GET("api/fx")
    suspend fun fxRates(): FxDto

    @POST("api/devices")
    suspend fun registerDevice(@Body body: DeviceRegistration): Response<Unit>

    @GET("api/settings/email")
    suspend fun emailSettings(): EmailSettingsDto

    @PUT("api/settings/email")
    suspend fun updateEmailSettings(@Body body: EmailSettingsDto): EmailSettingsDto
}
