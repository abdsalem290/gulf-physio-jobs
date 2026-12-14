package com.gulfphysio.jobs.scheduler

import android.content.Context
import androidx.hilt.work.HiltWorker
import androidx.work.CoroutineWorker
import androidx.work.ForegroundInfo
import androidx.work.WorkerParameters
import com.gulfphysio.jobs.data.repository.JobRepository
import com.gulfphysio.jobs.domain.model.ReportTrigger
import com.gulfphysio.jobs.notification.NotificationHelper
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject

@HiltWorker
class DailyReportWorker @AssistedInject constructor(
    @Assisted appContext: Context,
    @Assisted params: WorkerParameters,
    private val repository: JobRepository,
    private val notifications: NotificationHelper,
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result {
        val trigger = inputData.getString(KEY_TRIGGER)
            ?.let { runCatching { ReportTrigger.valueOf(it) }.getOrNull() }
            ?: ReportTrigger.SCHEDULED

        // The safety-net run does nothing if today's 2:00 PM report already arrived.
        if (trigger == ReportTrigger.BACKUP && repository.hasScheduledReportFor(JobRepository.today())) {
            return Result.success()
        }

        val result = repository.syncLatestReport(trigger)
        val sync = result.getOrNull()
        return when {
            sync != null -> {
                notifications.showDailyReport(sync.report)
                Result.success()
            }
            runAttemptCount < MAX_ATTEMPTS -> Result.retry()
            else -> {
                notifications.showSyncFailed()
                Result.failure()
            }
        }
    }

    override suspend fun getForegroundInfo(): ForegroundInfo = notifications.syncForegroundInfo()

    companion object {
        const val KEY_TRIGGER = "trigger"
        private const val MAX_ATTEMPTS = 4
    }
}
