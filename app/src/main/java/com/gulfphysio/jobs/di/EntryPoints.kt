package com.gulfphysio.jobs.di

import com.gulfphysio.jobs.data.repository.JobRepository
import com.gulfphysio.jobs.notification.NotificationHelper
import com.gulfphysio.jobs.scheduler.DailyReportScheduler
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import kotlinx.coroutines.CoroutineScope

/** Used by BroadcastReceivers and the FCM service, which are created by the system. */
@EntryPoint
@InstallIn(SingletonComponent::class)
interface ReportEntryPoint {
    fun scheduler(): DailyReportScheduler
    fun repository(): JobRepository
    fun notifications(): NotificationHelper
    @ApplicationScope fun appScope(): CoroutineScope
}
