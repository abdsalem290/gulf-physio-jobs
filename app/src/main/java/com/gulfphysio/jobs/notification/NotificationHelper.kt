package com.gulfphysio.jobs.notification

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.ForegroundInfo
import com.gulfphysio.jobs.MainActivity
import com.gulfphysio.jobs.R
import com.gulfphysio.jobs.domain.model.DailyReport
import com.gulfphysio.jobs.domain.model.GulfCountry
import com.gulfphysio.jobs.util.LocaleManager
import com.gulfphysio.jobs.util.countryName
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class NotificationHelper @Inject constructor(
    @ApplicationContext private val context: Context,
) {
    private val manager = NotificationManagerCompat.from(context)

    fun createChannels() {
        val res = LocaleManager.localizedContext(context)
        val daily = NotificationChannel(
            CHANNEL_DAILY,
            res.getString(R.string.channel_daily_name),
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = res.getString(R.string.channel_daily_desc)
            enableVibration(true)
            setShowBadge(true)
        }
        val sync = NotificationChannel(
            CHANNEL_SYNC,
            res.getString(R.string.channel_sync_name),
            NotificationManager.IMPORTANCE_MIN,
        )
        context.getSystemService(NotificationManager::class.java)
            .createNotificationChannels(listOf(daily, sync))
    }

    fun canPostNotifications(): Boolean =
        (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED) && manager.areNotificationsEnabled()

    /** High-priority 2:00 PM alert with a one-tap deep link to that day's report. */
    fun showDailyReport(report: DailyReport) {
        if (!canPostNotifications()) return
        val res = LocaleManager.localizedContext(context)

        val title = if (report.newCount > 0) {
            res.resources.getQuantityString(R.plurals.notif_new_vacancies_title, report.newCount, report.newCount)
        } else {
            res.getString(R.string.notif_no_new_title)
        }
        val countryLines = GulfCountry.entries
            .filter { (report.countsByCountry[it] ?: 0) > 0 }
            .joinToString("\n") {
                "${it.flag} " + res.getString(R.string.notif_country_line, res.countryName(it), report.countsByCountry[it] ?: 0)
            }
        val summary = res.getString(R.string.notif_total_line, report.totalCount)
        val body = if (countryLines.isEmpty()) summary else "$summary\n$countryLines"

        val notification = NotificationCompat.Builder(context, CHANNEL_DAILY)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setColor(ContextCompat.getColor(context, R.color.brand_primary))
            .setContentTitle(title)
            .setContentText(summary)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setNumber(report.newCount)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(reportPendingIntent(report.id))
            .build()
        notifySafely(notificationIdFor(report), notification)
    }

    fun showSyncFailed() {
        if (!canPostNotifications()) return
        val res = LocaleManager.localizedContext(context)
        val notification = NotificationCompat.Builder(context, CHANNEL_DAILY)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setContentTitle(res.getString(R.string.notif_sync_failed_title))
            .setContentText(res.getString(R.string.notif_sync_failed_body))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .setContentIntent(reportPendingIntent(null))
            .build()
        notifySafely(ID_SYNC_FAILED, notification)
    }

    fun syncForegroundInfo(): ForegroundInfo {
        val res = LocaleManager.localizedContext(context)
        val notification = NotificationCompat.Builder(context, CHANNEL_SYNC)
            .setSmallIcon(R.drawable.ic_stat_notify)
            .setContentTitle(res.getString(R.string.notif_syncing))
            .setOngoing(true)
            .build()
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ForegroundInfo(ID_SYNC, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            ForegroundInfo(ID_SYNC, notification)
        }
    }

    private fun reportPendingIntent(reportId: Long?): PendingIntent {
        val uri = Uri.parse(if (reportId != null) "gulfphysio://report/$reportId" else "gulfphysio://report/latest")
        val intent = Intent(Intent.ACTION_VIEW, uri, context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(
            context,
            (reportId ?: 0L).toInt(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun notifySafely(id: Int, notification: android.app.Notification) {
        try {
            manager.notify(id, notification)
        } catch (_: SecurityException) {
            // Permission revoked between the check and the call.
        }
    }

    /** One notification per day: the scheduled alarm, the FCM push and the safety net collapse into it. */
    private fun notificationIdFor(report: DailyReport): Int =
        ID_DAILY_BASE + report.reportDate.dayOfYear

    companion object {
        const val CHANNEL_DAILY = "physiology_daily_alerts"
        const val CHANNEL_SYNC = "background_sync"
        private const val ID_DAILY_BASE = 14_000
        private const val ID_SYNC = 13_999
        private const val ID_SYNC_FAILED = 13_998
    }
}
