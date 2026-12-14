package com.gulfphysio.jobs.ui.settings

import android.util.Patterns
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.gulfphysio.jobs.data.prefs.SettingsRepository
import com.gulfphysio.jobs.data.repository.JobRepository
import com.gulfphysio.jobs.notification.NotificationHelper
import com.gulfphysio.jobs.scheduler.DailyReportScheduler
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import javax.inject.Inject

data class SettingsUiState(
    val loaded: Boolean = false,
    val recipients: List<String> = SettingsRepository.DEFAULT_RECIPIENTS,
    val emailEnabled: Boolean = true,
    val backendUrl: String = "",
    val apiKey: String = "",
    val newRecipient: String = "",
    val newRecipientError: Boolean = false,
    val saving: Boolean = false,
    val triggering: Boolean = false,
    val notificationsAllowed: Boolean = true,
    val exactAlarmAllowed: Boolean = true,
)

sealed interface SettingsEvent {
    data object Saved : SettingsEvent
    data class SavedLocally(val reason: String) : SettingsEvent
    data class TriggerDone(val total: Int, val emailSent: Boolean) : SettingsEvent
    data class TriggerFailed(val reason: String) : SettingsEvent
}

@HiltViewModel
class EmailReportSettingsViewModel @Inject constructor(
    private val settings: SettingsRepository,
    private val repository: JobRepository,
    private val scheduler: DailyReportScheduler,
    private val notifications: NotificationHelper,
) : ViewModel() {

    private val _state = MutableStateFlow(SettingsUiState())
    val state: StateFlow<SettingsUiState> = _state.asStateFlow()
    private val _events = MutableSharedFlow<SettingsEvent>(extraBufferCapacity = 4)
    val events: SharedFlow<SettingsEvent> = _events

    init {
        viewModelScope.launch {
            val s = settings.settings.first()
            _state.update {
                it.copy(
                    loaded = true,
                    recipients = s.recipients,
                    emailEnabled = s.emailEnabled,
                    backendUrl = s.backendUrl,
                    apiKey = s.apiKey,
                )
            }
        }
        refreshPermissions()
    }

    fun refreshPermissions() = _state.update {
        it.copy(
            notificationsAllowed = notifications.canPostNotifications(),
            exactAlarmAllowed = scheduler.canScheduleExactAlarms(),
        )
    }

    fun exactAlarmSettingsIntent() = scheduler.exactAlarmSettingsIntent()

    fun onNewRecipientChange(v: String) = _state.update { it.copy(newRecipient = v, newRecipientError = false) }
    fun onEmailEnabledChange(v: Boolean) = _state.update { it.copy(emailEnabled = v) }
    fun onBackendUrlChange(v: String) = _state.update { it.copy(backendUrl = v) }
    fun onApiKeyChange(v: String) = _state.update { it.copy(apiKey = v) }

    fun addRecipient() {
        val email = _state.value.newRecipient.trim()
        if (!Patterns.EMAIL_ADDRESS.matcher(email).matches()) {
            _state.update { it.copy(newRecipientError = true) }
            return
        }
        _state.update {
            it.copy(recipients = (it.recipients + email).distinctBy(String::lowercase), newRecipient = "")
        }
    }

    fun removeRecipient(email: String) = _state.update { it.copy(recipients = it.recipients - email) }

    fun save() {
        val s = _state.value
        viewModelScope.launch {
            _state.update { it.copy(saving = true) }
            settings.updateServer(s.backendUrl, s.apiKey)
            settings.updateEmail(s.recipients, s.emailEnabled)
            repository.pushEmailSettings(s.recipients, s.emailEnabled)
                .onSuccess { _events.tryEmit(SettingsEvent.Saved) }
                .onFailure { _events.tryEmit(SettingsEvent.SavedLocally(it.message ?: it.javaClass.simpleName)) }
            _state.update { it.copy(saving = false) }
        }
    }

    fun triggerNow() {
        if (_state.value.triggering) return
        viewModelScope.launch {
            _state.update { it.copy(triggering = true) }
            // Make sure the latest recipients/server are used for this run.
            settings.updateServer(_state.value.backendUrl, _state.value.apiKey)
            settings.updateEmail(_state.value.recipients, _state.value.emailEnabled)
            repository.triggerReportNow(sendEmail = true)
                .onSuccess {
                    notifications.showDailyReport(it.report)
                    _events.tryEmit(SettingsEvent.TriggerDone(it.report.totalCount, it.report.emailSent))
                }
                .onFailure { _events.tryEmit(SettingsEvent.TriggerFailed(it.message ?: it.javaClass.simpleName)) }
            _state.update { it.copy(triggering = false) }
        }
    }
}
