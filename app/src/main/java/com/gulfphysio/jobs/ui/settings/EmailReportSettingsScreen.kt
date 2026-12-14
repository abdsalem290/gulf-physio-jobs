package com.gulfphysio.jobs.ui.settings

import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Email
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.gulfphysio.jobs.R
import com.gulfphysio.jobs.ui.theme.SuccessGreen
import com.gulfphysio.jobs.util.LocaleManager

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EmailReportSettingsScreen(
    onBack: () -> Unit,
    viewModel: EmailReportSettingsViewModel = hiltViewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val snackbar = remember { SnackbarHostState() }
    val yes = stringResource(R.string.yes)
    val no = stringResource(R.string.no)

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { viewModel.refreshPermissions() }
    LaunchedEffect(Unit) {
        viewModel.events.collect { e ->
            snackbar.showSnackbar(
                when (e) {
                    SettingsEvent.Saved -> context.getString(R.string.settings_saved)
                    is SettingsEvent.SavedLocally -> context.getString(R.string.settings_saved_local, e.reason)
                    is SettingsEvent.TriggerDone -> context.getString(R.string.trigger_success, e.total, if (e.emailSent) yes else no)
                    is SettingsEvent.TriggerFailed -> context.getString(R.string.trigger_failed, e.reason)
                },
            )
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.settings_title)) },
                navigationIcon = {
                    IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back)) }
                },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // ---- Language ----
            Section(stringResource(R.string.language_section)) {
                val current = LocaleManager.currentLanguage(context)
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                    SegmentedButton(
                        selected = current == LocaleManager.ENGLISH,
                        onClick = { LocaleManager.setLanguage(context, LocaleManager.ENGLISH) },
                        shape = SegmentedButtonDefaults.itemShape(0, 2),
                    ) { Text(stringResource(R.string.lang_english)) }
                    SegmentedButton(
                        selected = current == LocaleManager.ARABIC,
                        onClick = { LocaleManager.setLanguage(context, LocaleManager.ARABIC) },
                        shape = SegmentedButtonDefaults.itemShape(1, 2),
                    ) { Text(stringResource(R.string.lang_arabic)) }
                }
            }

            // ---- Recipients ----
            Section(stringResource(R.string.recipients_title)) {
                state.recipients.forEach { email ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.Email, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        // Email addresses always read left-to-right, also in Arabic.
                        Text(
                            email,
                            Modifier.weight(1f),
                            style = MaterialTheme.typography.bodyLarge.copy(textDirection = TextDirection.Ltr),
                        )
                        IconButton(onClick = { viewModel.removeRecipient(email) }) {
                            Icon(Icons.Outlined.Close, stringResource(R.string.remove))
                        }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(
                        value = state.newRecipient,
                        onValueChange = viewModel::onNewRecipientChange,
                        label = { Text(stringResource(R.string.add_recipient)) },
                        placeholder = { Text(stringResource(R.string.recipient_hint)) },
                        isError = state.newRecipientError,
                        supportingText = if (state.newRecipientError) {
                            { Text(stringResource(R.string.invalid_email)) }
                        } else {
                            null
                        },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
                        modifier = Modifier.weight(1f),
                    )
                    IconButton(onClick = viewModel::addRecipient) { Icon(Icons.Outlined.Add, stringResource(R.string.add_recipient)) }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.email_enabled), Modifier.weight(1f))
                    Switch(checked = state.emailEnabled, onCheckedChange = viewModel::onEmailEnabledChange)
                }
                Text(stringResource(R.string.email_schedule_info), style = MaterialTheme.typography.bodySmall)
            }

            // ---- Delivery permissions ----
            Section(stringResource(R.string.permissions_section)) {
                PermissionRow(
                    label = stringResource(R.string.notif_permission),
                    granted = state.notificationsAllowed,
                    onFix = {
                        context.startActivity(
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName),
                        )
                    },
                )
                PermissionRow(
                    label = stringResource(R.string.exact_alarm_permission),
                    granted = state.exactAlarmAllowed,
                    onFix = { viewModel.exactAlarmSettingsIntent()?.let(context::startActivity) },
                )
            }

            // ---- Server ----
            Section(stringResource(R.string.backend_section)) {
                OutlinedTextField(
                    value = state.backendUrl,
                    onValueChange = viewModel::onBackendUrlChange,
                    label = { Text(stringResource(R.string.backend_url)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = state.apiKey,
                    onValueChange = viewModel::onApiKeyChange,
                    label = { Text(stringResource(R.string.api_key)) },
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            Button(
                onClick = viewModel::save,
                enabled = state.loaded && !state.saving,
                modifier = Modifier.fillMaxWidth().height(50.dp),
            ) { Text(stringResource(R.string.save_sync)) }

            // ---- Test ----
            Section(stringResource(R.string.test_section)) {
                FilledTonalButton(
                    onClick = viewModel::triggerNow,
                    enabled = state.loaded && !state.triggering,
                    modifier = Modifier.fillMaxWidth().height(52.dp),
                ) {
                    if (state.triggering) {
                        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(12.dp))
                        Text(stringResource(R.string.triggering))
                    } else {
                        Text(stringResource(R.string.trigger_now))
                    }
                }
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
private fun Section(title: String, content: @Composable () -> Unit) {
    Card {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            content()
        }
    }
}

@Composable
private fun PermissionRow(label: String, granted: Boolean, onFix: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Text(
            stringResource(if (granted) R.string.granted else R.string.not_granted),
            color = if (granted) SuccessGreen else MaterialTheme.colorScheme.error,
            style = MaterialTheme.typography.labelLarge,
        )
        if (!granted) TextButton(onClick = onFix) { Text(stringResource(R.string.grant)) }
    }
}
