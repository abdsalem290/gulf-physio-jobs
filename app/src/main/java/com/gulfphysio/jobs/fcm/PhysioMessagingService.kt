package com.gulfphysio.jobs.fcm

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.gulfphysio.jobs.di.ReportEntryPoint
import com.gulfphysio.jobs.domain.model.ReportTrigger
import com.gulfphysio.jobs.util.LocaleManager
import dagger.hilt.android.EntryPointAccessors
import kotlinx.coroutines.launch

/**
 * The backend sends a high-priority data message to topic [TOPIC] at 14:00 (UTC+3). High-priority
 * FCM briefly exempts the app from Doze, so the report is fetched and shown immediately.
 */
class PhysioMessagingService : FirebaseMessagingService() {

    private val entryPoint by lazy {
        EntryPointAccessors.fromApplication(applicationContext, ReportEntryPoint::class.java)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        if (message.data["type"] == TYPE_DAILY_REPORT) {
            entryPoint.scheduler().enqueueImmediate(ReportTrigger.PUSH)
        }
    }

    override fun onNewToken(token: String) {
        entryPoint.appScope().launch {
            entryPoint.repository().registerDevice(token, LocaleManager.currentLanguage(applicationContext))
        }
    }

    companion object {
        const val TOPIC = "physiology_daily_alerts"
        const val TYPE_DAILY_REPORT = "daily_report"
    }
}
