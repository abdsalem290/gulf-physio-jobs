package com.gulfphysio.jobs.scheduler

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.net.Uri
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.workDataOf
import com.gulfphysio.jobs.domain.model.ReportTrigger
import dagger.hilt.android.qualifiers.ApplicationContext
import java.time.Duration
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Guarantees the 2:00 PM (UTC+3) daily briefing:
 *  1. AlarmManager.setExactAndAllowWhileIdle fires at 14:00:00 even in Doze → [AlarmReceiver].
 *  2. A daily WorkManager job at ~14:10 is a safety net if the alarm was missed (force-stop, OEM killers).
 *  3. [BootReceiver] re-arms both after reboot, app update, time or timezone change.
 *  4. The backend also sends a high-priority FCM push at 14:00 (see PhysioMessagingService).
 */
@Singleton
class DailyReportScheduler @Inject constructor(
    @ApplicationContext private val context: Context,
) {
    private val alarmManager = context.getSystemService(AlarmManager::class.java)
    private val workManager get() = WorkManager.getInstance(context)

    fun scheduleAll() {
        scheduleNextAlarm()
        scheduleSafetyNetWork()
    }

    fun canScheduleExactAlarms(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarmManager.canScheduleExactAlarms()

    fun exactAlarmSettingsIntent(): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:${context.packageName}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        } else {
            null
        }

    fun nextTrigger(now: ZonedDateTime = ZonedDateTime.now(REPORT_ZONE)): ZonedDateTime {
        val today = now.withZoneSameInstant(REPORT_ZONE)
            .withHour(REPORT_HOUR).withMinute(REPORT_MINUTE).withSecond(0).withNano(0)
        return if (today.isAfter(now)) today else today.plusDays(1)
    }

    fun scheduleNextAlarm() {
        val triggerAt = nextTrigger().toInstant().toEpochMilli()
        val pending = alarmPendingIntent()
        if (canScheduleExactAlarms()) {
            alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pending)
        } else {
            // Without the permission Android may delay this by a few minutes; the UI asks the user to allow it.
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pending)
        }
    }

    private fun scheduleSafetyNetWork() {
        val now = ZonedDateTime.now(REPORT_ZONE)
        val delay = Duration.between(now, nextTrigger(now).plusMinutes(SAFETY_NET_OFFSET_MIN))
        val request = PeriodicWorkRequestBuilder<DailyReportWorker>(24, TimeUnit.HOURS, 30, TimeUnit.MINUTES)
            .setInitialDelay(delay.toMillis(), TimeUnit.MILLISECONDS)
            .setConstraints(networkConstraint())
            .setInputData(workDataOf(DailyReportWorker.KEY_TRIGGER to ReportTrigger.BACKUP.name))
            .addTag(TAG)
            .build()
        workManager.enqueueUniquePeriodicWork(SAFETY_NET_WORK, ExistingPeriodicWorkPolicy.KEEP, request)
    }

    /** Runs the report fetch as soon as possible (expedited), with retries on network failure. */
    fun enqueueImmediate(trigger: ReportTrigger) {
        val request = OneTimeWorkRequestBuilder<DailyReportWorker>()
            .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
            .setConstraints(networkConstraint())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .setInputData(workDataOf(DailyReportWorker.KEY_TRIGGER to trigger.name))
            .addTag(TAG)
            .build()
        workManager.enqueueUniqueWork("$IMMEDIATE_WORK_PREFIX${trigger.name}", ExistingWorkPolicy.REPLACE, request)
    }

    private fun networkConstraint() =
        Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

    private fun alarmPendingIntent(): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            ALARM_REQUEST_CODE,
            Intent(context, AlarmReceiver::class.java).setAction(ACTION_DAILY_REPORT),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    companion object {
        const val REPORT_HOUR = 14
        const val REPORT_MINUTE = 0
        /** Jordan (UTC+3 year-round), matching the 14:00 UTC+3 requirement. */
        val REPORT_ZONE: ZoneId = ZoneId.of("Asia/Amman")
        const val ACTION_DAILY_REPORT = "com.gulfphysio.jobs.action.DAILY_REPORT"
        private const val ALARM_REQUEST_CODE = 1400
        private const val SAFETY_NET_OFFSET_MIN = 10L
        private const val SAFETY_NET_WORK = "daily_report_safety_net"
        private const val IMMEDIATE_WORK_PREFIX = "daily_report_now_"
        private const val TAG = "daily_report"
    }
}
