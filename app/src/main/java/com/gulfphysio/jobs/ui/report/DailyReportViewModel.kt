package com.gulfphysio.jobs.ui.report

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.gulfphysio.jobs.data.repository.JobRepository
import com.gulfphysio.jobs.domain.model.DailyReport
import com.gulfphysio.jobs.domain.model.JobPosting
import com.gulfphysio.jobs.ui.navigation.Routes
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class DailyReportUiState(val report: DailyReport? = null, val jobs: List<JobPosting> = emptyList())

@OptIn(ExperimentalCoroutinesApi::class)
@HiltViewModel
class DailyReportViewModel @Inject constructor(
    savedStateHandle: SavedStateHandle,
    private val repository: JobRepository,
) : ViewModel() {
    private val reportId: Long = savedStateHandle["reportId"] ?: Routes.LATEST

    val state: StateFlow<DailyReportUiState> =
        (if (reportId == Routes.LATEST) repository.observeLatestReport() else repository.observeReport(reportId))
            .onEach { r -> if (r != null && !r.isRead) viewModelScope.launch { repository.markRead(r.id) } }
            .flatMapLatest { r ->
                if (r == null) flowOf(DailyReportUiState()) else repository.observeJobs(r.id).map { DailyReportUiState(r, it) }
            }
            .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), DailyReportUiState())
}
