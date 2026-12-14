package com.gulfphysio.jobs.ui.dashboard

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.gulfphysio.jobs.data.prefs.SettingsRepository
import com.gulfphysio.jobs.data.repository.JobRepository
import com.gulfphysio.jobs.domain.model.DailyReport
import com.gulfphysio.jobs.domain.model.GulfCountry
import com.gulfphysio.jobs.domain.model.JobPosting
import com.gulfphysio.jobs.domain.model.ReportTrigger
import com.gulfphysio.jobs.domain.salary.JodSalaryConverter
import com.gulfphysio.jobs.notification.NotificationHelper
import com.gulfphysio.jobs.scheduler.DailyReportScheduler
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.time.ZonedDateTime
import javax.inject.Inject

data class DashboardUiState(
    val report: DailyReport? = null,
    val jobs: List<JobPosting> = emptyList(),
    val selectedCountry: GulfCountry? = null,
    val converter: JodSalaryConverter = JodSalaryConverter(),
    val unreadCount: Int = 0,
    val isTriggering: Boolean = false,
    val isRefreshing: Boolean = false,
    val nextRun: ZonedDateTime? = null,
    val exactAlarmAllowed: Boolean = true,
    val notificationsAllowed: Boolean = true,
    val notificationPermissionAsked: Boolean = true,
)

sealed interface DashboardEvent {
    data class TriggerDone(val total: Int, val emailSent: Boolean) : DashboardEvent
    data class TriggerFailed(val reason: String) : DashboardEvent
    data class RefreshFailed(val reason: String) : DashboardEvent
}

private data class Transient(
    val selected: GulfCountry? = null,
    val triggering: Boolean = false,
    val refreshing: Boolean = false,
    val exactAllowed: Boolean = true,
    val notifAllowed: Boolean = true,
)

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class DashboardViewModel @Inject constructor(
    private val repository: JobRepository,
    private val scheduler: DailyReportScheduler,
    private val notifications: NotificationHelper,
    private val settings: SettingsRepository,
) : ViewModel() {

    private val transient = MutableStateFlow(Transient())
    private val _events = MutableSharedFlow<DashboardEvent>(extraBufferCapacity = 4)
    val events: SharedFlow<DashboardEvent> = _events

    private val reportWithJobs = repository.observeLatestReport().flatMapLatest { report ->
        if (report == null) {
            flowOf<Pair<DailyReport?, List<JobPosting>>>(null to emptyList())
        } else {
            repository.observeJobs(report.id).map<List<JobPosting>, Pair<DailyReport?, List<JobPosting>>> { report to it }
        }
    }

    val state: StateFlow<DashboardUiState> = combine(
        reportWithJobs,
        transient,
        repository.observeConverter(),
        repository.observeUnreadCount(),
        settings.settings,
    ) { (report, jobs), t, converter, unread, s ->
        DashboardUiState(
            report = report,
            jobs = if (t.selected == null) jobs else jobs.filter { it.country == t.selected },
            selectedCountry = t.selected,
            converter = converter,
            unreadCount = unread,
            isTriggering = t.triggering,
            isRefreshing = t.refreshing,
            nextRun = scheduler.nextTrigger(),
            exactAlarmAllowed = t.exactAllowed,
            notificationsAllowed = t.notifAllowed,
            notificationPermissionAsked = s.notificationPermissionAsked,
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), DashboardUiState())

    fun selectCountry(country: GulfCountry?) = transient.update { it.copy(selected = country) }

    fun refreshPermissions() {
        transient.update {
            it.copy(
                exactAllowed = scheduler.canScheduleExactAlarms(),
                notifAllowed = notifications.canPostNotifications(),
            )
        }
        // Re-arm in case the exact-alarm permission was just granted.
        scheduler.scheduleNextAlarm()
    }

    fun markNotificationPermissionAsked() = viewModelScope.launch { settings.markNotificationPermissionAsked() }

    fun exactAlarmSettingsIntent() = scheduler.exactAlarmSettingsIntent()

    /** Pull-to-refresh: fetch the latest prepared report without sending email. */
    fun refresh() {
        if (transient.value.refreshing) return
        viewModelScope.launch {
            transient.update { it.copy(refreshing = true) }
            repository.syncLatestReport(ReportTrigger.REFRESH)
                .onFailure { _events.tryEmit(DashboardEvent.RefreshFailed(it.message ?: it.javaClass.simpleName)) }
            transient.update { it.copy(refreshing = false) }
        }
    }

    /** "Trigger 2:00 PM Report & Email Now". */
    fun triggerNow() {
        if (transient.value.triggering) return
        viewModelScope.launch {
            transient.update { it.copy(triggering = true) }
            repository.triggerReportNow(sendEmail = true)
                .onSuccess { sync ->
                    notifications.showDailyReport(sync.report)
                    _events.tryEmit(DashboardEvent.TriggerDone(sync.report.totalCount, sync.report.emailSent))
                }
                .onFailure { _events.tryEmit(DashboardEvent.TriggerFailed(it.message ?: it.javaClass.simpleName)) }
            transient.update { it.copy(triggering = false) }
        }
    }
}
