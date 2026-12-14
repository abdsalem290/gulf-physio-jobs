package com.gulfphysio.jobs.ui.detail

import android.content.Intent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.gulfphysio.jobs.R
import com.gulfphysio.jobs.domain.model.JobPosting
import com.gulfphysio.jobs.domain.salary.JodSalaryConverter
import com.gulfphysio.jobs.ui.components.InfoChip
import com.gulfphysio.jobs.ui.components.LanguageToggleButton
import com.gulfphysio.jobs.ui.components.NewBadge
import com.gulfphysio.jobs.ui.components.currentLocale
import com.gulfphysio.jobs.ui.components.localized
import com.gulfphysio.jobs.util.Formatters
import com.gulfphysio.jobs.util.labelRes

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun JobDetailScreen(onBack: () -> Unit, viewModel: JobDetailViewModel = hiltViewModel()) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val job = state.job

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.job_detail_title)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back))
                    }
                },
                actions = {
                    LanguageToggleButton()
                    if (job != null) {
                        IconButton(onClick = {
                            val text = "${job.title} — ${job.university}\n${job.applyUrl}"
                            context.startActivity(
                                Intent.createChooser(
                                    Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text),
                                    null,
                                ),
                            )
                        }) { Icon(Icons.Outlined.Share, stringResource(R.string.share)) }
                    }
                },
            )
        },
    ) { padding ->
        if (job == null) return@Scaffold
        JobDetailContent(job, state.converter, Modifier.padding(padding))
    }
}

@Composable
private fun JobDetailContent(job: JobPosting, converter: JodSalaryConverter, modifier: Modifier) {
    val locale = currentLocale()
    val uriHandler = LocalUriHandler.current
    val cur = job.salary.currency
    fun jodOf(amount: Double) = converter.toJod(amount, cur) ?: (amount * (job.salary.totalMonthlyJod / job.salary.totalMonthlyLocal))

    Column(
        modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row {
            Text(
                "${job.country.flag}  ${localized(job.university, job.universityAr)}",
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.weight(1f),
            )
            if (job.isNew) NewBadge()
        }
        Text(localized(job.title, job.titleAr), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            job.ranks.forEach { InfoChip(stringResource(it.labelRes())) }
        }
        val place = listOfNotNull(job.city, stringResource(job.country.labelRes())).joinToString(", ")
        Text(place, style = MaterialTheme.typography.bodyMedium)
        job.department?.let {
            Text("${stringResource(R.string.department)}: $it", style = MaterialTheme.typography.bodyMedium)
        }

        // Salary table: local currency and JOD side by side.
        Card {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.salary_title), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                SalaryRow(stringResource(R.string.salary_local), stringResource(R.string.salary_jod), header = true)
                job.salary.baseMonthly?.let {
                    SalaryRow(
                        stringResource(R.string.salary_base),
                        Formatters.money(it, cur, locale) + "  |  " + Formatters.money(jodOf(it), "JOD", locale),
                    )
                }
                job.salary.allowancesMonthly.forEach { (key, amount) ->
                    val label = when (key) {
                        "housing" -> stringResource(R.string.salary_housing)
                        "transport", "transportation" -> stringResource(R.string.salary_transport)
                        "academic" -> stringResource(R.string.salary_academic)
                        else -> stringResource(R.string.salary_other)
                    }
                    SalaryRow(label, Formatters.money(amount, cur, locale) + "  |  " + Formatters.money(jodOf(amount), "JOD", locale))
                }
                HorizontalDivider()
                SalaryRow(
                    stringResource(R.string.salary_total),
                    Formatters.money(job.salary.totalMonthlyLocal, cur, locale) + "  |  " +
                        Formatters.money(job.salary.totalMonthlyJod, "JOD", locale),
                    bold = true,
                )
                if (job.salary.estimated) {
                    Text(stringResource(R.string.salary_estimated), style = MaterialTheme.typography.labelSmall)
                }
                job.salary.note?.let { Text(it, style = MaterialTheme.typography.labelSmall) }
            }
        }

        Column {
            Text(stringResource(R.string.deadline), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            Text(job.deadline?.let { Formatters.date(it, locale) } ?: stringResource(R.string.deadline_open))
        }

        if (job.requirements.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.requirements), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                job.requirements.forEach { Text("•  $it", style = MaterialTheme.typography.bodyMedium) }
            }
        }

        Text(stringResource(R.string.source, job.source), style = MaterialTheme.typography.labelMedium)
        Button(onClick = { uriHandler.openUri(job.applyUrl) }, modifier = Modifier.fillMaxWidth().height(50.dp)) {
            Icon(Icons.AutoMirrored.Filled.OpenInNew, null)
            Text("  " + stringResource(R.string.apply_now))
        }
        Spacer(Modifier.height(24.dp))
    }
}

@Composable
private fun SalaryRow(label: String, value: String, header: Boolean = false, bold: Boolean = false) {
    Row(Modifier.fillMaxWidth()) {
        Text(
            if (header) "" else label,
            Modifier.weight(1f),
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = if (bold) FontWeight.Bold else FontWeight.Normal,
        )
        Text(
            if (header) "$label  |  $value" else value,
            style = if (header) MaterialTheme.typography.labelSmall else MaterialTheme.typography.bodyMedium,
            fontWeight = if (bold) FontWeight.Bold else FontWeight.Normal,
        )
    }
}
