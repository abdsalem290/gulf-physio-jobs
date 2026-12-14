package com.gulfphysio.jobs.scheduler

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.gulfphysio.jobs.di.ReportEntryPoint
import dagger.hilt.android.EntryPointAccessors

/** Re-arms the 2:00 PM alarm after reboot, app update, clock/timezone change or permission grant. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_LOCKED_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED",
            -> EntryPointAccessors
                .fromApplication(context.applicationContext, ReportEntryPoint::class.java)
                .scheduler()
                .scheduleAll()
        }
    }
}
