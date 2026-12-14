package com.gulfphysio.jobs.ui.dashboard

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Message
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.gulfphysio.jobs.R
import com.gulfphysio.jobs.domain.salary.JodSalaryConverter
import com.gulfphysio.jobs.ui.components.CountryFilterRow
import com.gulfphysio.jobs.ui.components.JobCard
import com.gulfphysio.jobs.ui.components.LanguageToggleButton
import com.gulfphysio.jobs.ui.components.currentLocale
import com.gulfphysio.jobs.util.Formatters

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DashboardScreen(
    onOpenJob: (Long) -> Unit,
    onOpenMessages: () -> Unit,
    onOpenSettings: () -> Unit,
    viewModel: DashboardViewModel = hiltViewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val snackbar = remember { SnackbarHostState() }
    val yes = stringResource(R.string.yes)
    val no = stringResource(R.string.no)

    val notifLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        viewModel.refreshPermissions()
    }
    fun requestNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        viewModel.markNotificationPermissionAsked()
    }

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { viewModel.refreshPermissions() }

    // Android 13+: ask once, gracefully, on first launch.
    LaunchedEffect(state.notificationPermissionAsked, state.notificationsAllowed) {
        if (!state.notificationPermissionAsked && !state.notificationsAllowed) requestNotifications()
    }

    LaunchedEffect(Unit) {
        viewModel.events.collect { e ->
            val msg = when (e) {
                is DashboardEvent.TriggerDone ->
                    context.getString(R.string.trigger_success, e.total, if (e.emailSent) yes else no)
                is DashboardEvent.TriggerFailed -> context.getString(R.string.trigger_failed, e.reason)
                is DashboardEvent.RefreshFailed -> context.getString(R.string.refresh_failed, e.reason)
            }
            snackbar.showSnackbar(msg)
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.dashboard_title)) },
                actions = {
                    LanguageToggleButton()
                    IconButton(onClick = onOpenMessages) {
                        BadgedBox(badge = {
                            if (state.unreadCount > 0) Badge { Text(state.unreadCount.toString()) }
                        }) {
                            Icon(Icons.AutoMirrored.Outlined.Message, stringResource(R.string.nav_messages))
                        }
                    }
                    IconButton(onClick = onOpenSettings) {
                        Icon(Icons.Outlined.Settings, stringResource(R.string.nav_settings))
                    }
                },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = state.isRefreshing,
            onRefresh = viewModel::refresh,
            modifier = Modifier.fillMaxSize().padding(padding),
        ) {
            LazyColumn(
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                if (!state.notificationsAllowed) {
                    item {
                        PermissionBanner(
                            text = stringResource(R.string.notif_permission_rationale),
                            onAllow = { requestNotifications() },
                        )
                    }
                }
                if (!state.exactAlarmAllowed) {
                    item {
                        PermissionBanner(
                            text = stringResource(R.string.exact_alarm_rationale),
                            onAllow = { viewModel.exactAlarmSettingsIntent()?.let(context::startActivity) },
                        )
                    }
                }
                item { SummaryCard(state) }
                item { ThresholdCard(state.converter) }
                item {
                    Button(
                        onClick = viewModel::triggerNow,
                        enabled = !state.isTriggering,
                        modifier = Modifier.fillMaxWidth().height(52.dp),
                    ) {
                        if (state.isTriggering) {
                            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                            Spacer(Modifier.width(12.dp))
                            Text(stringResource(R.string.triggering))
                        } else {
                            Icon(Icons.AutoMirrored.Outlined.Send, null)
                            Spacer(Modifier.width(8.dp))
                            Text(stringResource(R.string.trigger_now))
                        }
                    }
                }
                state.report?.let { report ->
                    item {
                        CountryFilterRow(
                            counts = report.countsByCountry,
                            selected = state.selectedCountry,
                            onSelect = viewModel::selectCountry,
                        )
                    }
                }
                if (state.report != null && state.jobs.isEmpty()) {
                    item {
                        Text(
                            stringResource(R.string.empty_jobs),
                            style = MaterialTheme.typography.bodyMedium,
                            modifier = Modifier.padding(vertical = 24.dp),
                        )
                    }
                }
                items(state.jobs, key = { it.id }) { job ->
                    JobCard(job = job, onClick = { onOpenJob(job.id) })
                }
            }
        }
    }
}

@Composable
private fun SummaryCard(state: DashboardUiState) {
    val locale = currentLocale()
    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)) {
        Column(Modifier.fillMaxWidth().padding(16.dp)) {
            val report = state.report
            if (report == null) {
                Text(stringResource(R.string.no_report_yet), style = MaterialTheme.typography.bodyLarge)
            } else {
                Text(
                    pluralStringResource(R.plurals.vacancies_count, report.totalCount, report.totalCount),
                    style = MaterialTheme.typography.headlineSmall,
                    fontWeight = FontWeight.Bold,
                )
                if (report.newCount > 0) {
                    Text(
                        stringResource(R.string.new_count, report.newCount),
                        color = MaterialTheme.colorScheme.secondary,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                Spacer(Modifier.height(4.dp))
                Text(
                    stringResource(R.string.last_report, Formatters.dateTime(report.generatedAtMillis, locale)),
                    style = MaterialTheme.typography.bodySmall,
                )
            }
            state.nextRun?.let {
                Spacer(Modifier.height(8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Schedule, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(
                        stringResource(R.string.next_report, Formatters.dateTime(it, locale)),
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
        }
    }
}

@Composable
private fun ThresholdCard(converter: JodSalaryConverter) {
    val locale = currentLocale()
    val equivalents = JodSalaryConverter.GULF_CURRENCIES.mapNotNull { cur ->
        converter.thresholdIn(cur)?.let { Formatters.money(it, cur, locale) }
    }.joinToString(" · ")
    Card {
        Column(Modifier.fillMaxWidth().padding(16.dp)) {
            Text(stringResource(R.string.threshold_title), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(4.dp))
            Text(stringResource(R.string.threshold_equivalents, equivalents), style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun PermissionBanner(text: String, onAllow: () -> Unit) {
    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer)) {
        Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.NotificationsActive, null)
            Spacer(Modifier.width(10.dp))
            Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
            TextButton(onClick = onAllow) { Text(stringResource(R.string.grant)) }
        }
    }
}
