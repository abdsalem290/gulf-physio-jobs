package com.gulfphysio.jobs.ui.detail

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.gulfphysio.jobs.data.repository.JobRepository
import com.gulfphysio.jobs.domain.model.JobPosting
import com.gulfphysio.jobs.domain.salary.JodSalaryConverter
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import javax.inject.Inject

data class JobDetailUiState(
    val job: JobPosting? = null,
    val converter: JodSalaryConverter = JodSalaryConverter(),
)

@HiltViewModel
class JobDetailViewModel @Inject constructor(
    savedStateHandle: SavedStateHandle,
    repository: JobRepository,
) : ViewModel() {
    private val jobId: Long = checkNotNull(savedStateHandle["jobId"])

    val state: StateFlow<JobDetailUiState> = combine(
        repository.observeJob(jobId),
        repository.observeConverter(),
    ) { job, converter -> JobDetailUiState(job, converter) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), JobDetailUiState())
}
