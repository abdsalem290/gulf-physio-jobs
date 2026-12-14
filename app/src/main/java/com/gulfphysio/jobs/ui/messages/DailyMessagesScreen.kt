package com.gulfphysio.jobs.ui.messages

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.MarkEmailRead
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.gulfphysio.jobs.R
import com.gulfphysio.jobs.domain.model.DailyReport
import com.gulfphysio.jobs.domain.model.GulfCountry
import com.gulfphysio.jobs.domain.model.ReportTrigger
import com.gulfphysio.jobs.ui.components.LanguageToggleButton
import com.gulfphysio.jobs.ui.components.currentLocale
import com.gulfphysio.jobs.util.Formatters

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DailyMessagesScreen(
    onBack: () -> Unit,
    onOpenReport: (Long) -> Unit,
    viewModel: DailyMessagesViewModel = hiltViewModel(),
) {
    val query by viewModel.query.collectAsStateWithLifecycle()
    val reports by viewModel.reports.collectAsStateWithLifecycle()

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.messages_title)) },
                navigationIcon = {
                    IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back)) }
                },
                actions = { LanguageToggleButton() },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            OutlinedTextField(
                value = query,
                onValueChange = viewModel::onQueryChange,
                leadingIcon = { Icon(Icons.Outlined.Search, null) },
                placeholder = { Text(stringResource(R.string.search_hint)) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            )
            if (reports.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.messages_empty))
                }
            } else {
                LazyColumn(
                    contentPadding = PaddingValues(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    items(reports, key = { it.id }) { report ->
                        MessageBubble(report, onClick = { onOpenReport(report.id) })
                    }
                }
            }
        }
    }
}

@Composable
private fun MessageBubble(report: DailyReport, onClick: () -> Unit) {
    val locale = currentLocale()
    Card(
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick),
        shape = RoundedCornerShape(topStart = 4.dp, topEnd = 18.dp, bottomStart = 18.dp, bottomEnd = 18.dp),
        colors = CardDefaults.cardColors(
            containerColor = if (report.isRead) MaterialTheme.colorScheme.surfaceVariant
            else MaterialTheme.colorScheme.primaryContainer,
        ),
    ) {
        Column(Modifier.padding(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (!report.isRead) {
                    Box(Modifier.size(8.dp).background(MaterialTheme.colorScheme.secondary, CircleShape))
                    Spacer(Modifier.width(8.dp))
                }
                Text(
                    Formatters.dateTime(report.generatedAtMillis, locale),
                    style = MaterialTheme.typography.labelMedium,
                    modifier = Modifier.weight(1f),
                )
                Text(stringResource(triggerLabel(report.trigger)), style = MaterialTheme.typography.labelSmall)
            }
            Spacer(Modifier.height(6.dp))
            Text(stringResource(R.string.report_greeting), style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(6.dp))
            Text(
                pluralStringResource(R.plurals.vacancies_count, report.totalCount, report.totalCount) +
                    if (report.newCount > 0) " · " + stringResource(R.string.new_count, report.newCount) else "",
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
            )
            val countries = GulfCountry.entries.filter { (report.countsByCountry[it] ?: 0) > 0 }
            if (countries.isNotEmpty()) {
                Spacer(Modifier.height(4.dp))
                Text(
                    countries.joinToString("  ") { c ->
                        "${c.flag} ${Formatters.number((report.countsByCountry[c] ?: 0).toDouble(), locale)}"
                    },
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
            Spacer(Modifier.height(6.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.MarkEmailRead, null, Modifier.size(16.dp))
                Spacer(Modifier.width(4.dp))
                Text(
                    stringResource(if (report.emailSent) R.string.email_sent_yes else R.string.email_sent_no),
                    style = MaterialTheme.typography.labelSmall,
                )
            }
        }
    }
}

fun triggerLabel(trigger: ReportTrigger): Int = when (trigger) {
    ReportTrigger.SCHEDULED -> R.string.trigger_scheduled
    ReportTrigger.PUSH -> R.string.trigger_push
    ReportTrigger.BACKUP -> R.string.trigger_backup
    ReportTrigger.MANUAL -> R.string.trigger_manual
    ReportTrigger.REFRESH -> R.string.trigger_refresh
}
