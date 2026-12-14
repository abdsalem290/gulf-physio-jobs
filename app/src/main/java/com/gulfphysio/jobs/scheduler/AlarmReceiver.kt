package com.gulfphysio.jobs.scheduler

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.gulfphysio.jobs.di.ReportEntryPoint
import com.gulfphysio.jobs.domain.model.ReportTrigger
import dagger.hilt.android.EntryPointAccessors
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Fires at exactly 14:00 (UTC+3). Tries a quick fetch inside the alarm's Doze allowance so the
 * notification lands on the minute; if the network is not ready it hands off to WorkManager, which
 * retries as soon as connectivity returns. Always re-arms tomorrow's alarm.
 */
class AlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != DailyReportScheduler.ACTION_DAILY_REPORT) return
        val ep = EntryPointAccessors.fromApplication(context.applicationContext, ReportEntryPoint::class.java)
        ep.scheduler().scheduleNextAlarm()

        val pending = goAsync()
        ep.appScope().launch {
            try {
                val result = withTimeoutOrNull(QUICK_FETCH_TIMEOUT_MS) {
                    ep.repository().syncLatestReport(ReportTrigger.SCHEDULED)
                }
                val sync = result?.getOrNull()
                if (sync != null) {
                    ep.notifications().showDailyReport(sync.report)
                } else {
                    ep.scheduler().enqueueImmediate(ReportTrigger.SCHEDULED)
                }
            } finally {
                pending.finish()
            }
        }
    }

    private companion object {
        const val QUICK_FETCH_TIMEOUT_MS = 8_000L
    }
}
