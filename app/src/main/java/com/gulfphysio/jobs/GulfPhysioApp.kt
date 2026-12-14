package com.gulfphysio.jobs

import android.app.Application
import androidx.hilt.work.HiltWorkerFactory
import androidx.work.Configuration
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.gulfphysio.jobs.data.repository.JobRepository
import com.gulfphysio.jobs.fcm.PhysioMessagingService
import com.gulfphysio.jobs.notification.NotificationHelper
import com.gulfphysio.jobs.scheduler.DailyReportScheduler
import com.gulfphysio.jobs.util.LocaleManager
import dagger.hilt.android.HiltAndroidApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import javax.inject.Inject

@HiltAndroidApp
class GulfPhysioApp : Application(), Configuration.Provider {

    private val appScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    @Inject lateinit var workerFactory: HiltWorkerFactory
    @Inject lateinit var scheduler: DailyReportScheduler
    @Inject lateinit var notifications: NotificationHelper
    @Inject lateinit var repository: JobRepository

    override val workManagerConfiguration: Configuration
        get() = Configuration.Builder().setWorkerFactory(workerFactory).build()

    override fun onCreate() {
        super.onCreate()
        notifications.createChannels()
        scheduler.scheduleAll()
        setUpPushIfConfigured()
    }

    /** FCM is optional: it only activates when the APK was built with a google-services.json. */
    private fun setUpPushIfConfigured() {
        if (FirebaseApp.getApps(this).isEmpty()) return
        appScope.launch {
            runCatching {
                val messaging = FirebaseMessaging.getInstance()
                messaging.subscribeToTopic(PhysioMessagingService.TOPIC).await()
                val token = messaging.token.await()
                repository.registerDevice(token, LocaleManager.currentLanguage(this@GulfPhysioApp))
            }
        }
    }
}
