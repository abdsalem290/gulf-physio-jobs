package com.gulfphysio.jobs.ui.report

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.gulfphysio.jobs.R
import com.gulfphysio.jobs.domain.model.GulfCountry
import com.gulfphysio.jobs.ui.components.JobCard
import com.gulfphysio.jobs.ui.components.LanguageToggleButton
import com.gulfphysio.jobs.ui.components.currentLocale
import com.gulfphysio.jobs.util.Formatters
import com.gulfphysio.jobs.util.labelRes

/** The rich daily briefing: summary by country, then ranked job cards grouped by country. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DailyReportScreen(
    onBack: () -> Unit,
    onOpenJob: (Long) -> Unit,
    viewModel: DailyReportViewModel = hiltViewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val locale = currentLocale()

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.report_title)) },
                navigationIcon = {
                    IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back)) }
                },
                actions = { LanguageToggleButton() },
            )
        },
    ) { padding ->
        val report = state.report
        LazyColumn(
            modifier = Modifier.fillMaxSize().padding(padding),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (report == null) {
                item { Text(stringResource(R.string.no_report_yet)) }
                return@LazyColumn
            }
            item {
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)) {
                    Column(Modifier.fillMaxWidth().padding(16.dp)) {
                        Text(Formatters.dateTime(report.generatedAtMillis, locale), style = MaterialTheme.typography.labelMedium)
                        Text(stringResource(R.string.report_greeting), style = MaterialTheme.typography.bodyMedium)
                        Text(
                            pluralStringResource(R.plurals.vacancies_count, report.totalCount, report.totalCount),
                            style = MaterialTheme.typography.headlineSmall,
                            fontWeight = FontWeight.Bold,
                        )
                        GulfCountry.entries.forEach { c ->
                            Text(
                                "${c.flag}  ${stringResource(c.labelRes())}: ${Formatters.number((report.countsByCountry[c] ?: 0).toDouble(), locale)}",
                                style = MaterialTheme.typography.bodyMedium,
                            )
                        }
                        Text(
                            stringResource(if (report.emailSent) R.string.email_sent_yes else R.string.email_sent_no),
                            style = MaterialTheme.typography.labelSmall,
                        )
                    }
                }
            }
            GulfCountry.entries.forEach { country ->
                val jobs = state.jobs.filter { it.country == country }
                if (jobs.isNotEmpty()) {
                    item(key = "h_${country.code}") {
                        Text(
                            "${country.flag}  ${stringResource(country.labelRes())}",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.padding(top = 8.dp),
                        )
                    }
                    items(jobs, key = { it.id }) { job -> JobCard(job, onClick = { onOpenJob(job.id) }) }
                }
            }
        }
    }
}
