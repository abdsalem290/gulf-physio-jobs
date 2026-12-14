package com.gulfphysio.jobs.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material.icons.outlined.Event
import androidx.compose.material.icons.outlined.School
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.gulfphysio.jobs.R
import com.gulfphysio.jobs.domain.model.GulfCountry
import com.gulfphysio.jobs.domain.model.JobPosting
import com.gulfphysio.jobs.util.Formatters
import com.gulfphysio.jobs.util.LocaleManager
import com.gulfphysio.jobs.util.labelRes
import java.util.Locale

@Composable
@ReadOnlyComposable
fun currentLocale(): Locale = LocalConfiguration.current.locales[0]

/** Picks the Arabic field when the UI is Arabic and one exists. */
@Composable
@ReadOnlyComposable
fun localized(en: String, ar: String?): String =
    if (Formatters.isArabic(currentLocale()) && !ar.isNullOrBlank()) ar else en

@Composable
fun LanguageToggleButton() {
    val context = LocalContext.current
    IconButton(onClick = { LocaleManager.toggle(context) }) {
        Icon(Icons.Filled.Translate, contentDescription = stringResource(R.string.switch_language))
    }
}

@Composable
fun CountryFilterRow(
    counts: Map<GulfCountry, Int>,
    selected: GulfCountry?,
    onSelect: (GulfCountry?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val locale = currentLocale()
    Row(
        modifier = modifier.horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        FilterChip(
            selected = selected == null,
            onClick = { onSelect(null) },
            label = { Text("${stringResource(R.string.all_countries)} · ${Formatters.number(counts.values.sum().toDouble(), locale)}") },
        )
        GulfCountry.entries.forEach { c ->
            FilterChip(
                selected = selected == c,
                onClick = { onSelect(if (selected == c) null else c) },
                label = { Text("${c.flag} ${stringResource(c.labelRes())} · ${Formatters.number((counts[c] ?: 0).toDouble(), locale)}") },
            )
        }
    }
}

@Composable
fun JobCard(job: JobPosting, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val locale = currentLocale()
    val context = LocalContext.current
    Card(
        modifier = modifier.fillMaxWidth().clickable(onClick = onClick),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.55f)),
    ) {
        Column(Modifier.padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = "${job.country.flag}  " + localized(job.university, job.universityAr),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.weight(1f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (job.isNew) NewBadge()
            }
            Spacer(Modifier.height(6.dp))
            Text(
                text = localized(job.title, job.titleAr),
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.School, null, Modifier.width(18.dp))
                Text(
                    job.ranks.joinToString(" / ") { context.getString(it.labelRes()) },
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
            Spacer(Modifier.height(10.dp))
            SalaryPair(
                local = Formatters.money(job.salary.totalMonthlyLocal, job.salary.currency, locale),
                jod = Formatters.money(job.salary.totalMonthlyJod, "JOD", locale),
                estimated = job.salary.estimated,
            )
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Event, null, Modifier.width(18.dp))
                Text(
                    text = job.deadline?.let { stringResource(R.string.deadline_value, Formatters.date(it, locale)) }
                        ?: stringResource(R.string.deadline_open),
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
    }
}

/** Original currency and JOD equivalent side by side. */
@Composable
fun SalaryPair(local: String, jod: String, estimated: Boolean, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        AmountBox(label = stringResource(R.string.salary_local), value = local, Modifier.weight(1f), highlight = false)
        AmountBox(label = stringResource(R.string.salary_jod), value = jod, Modifier.weight(1f), highlight = true)
    }
    if (estimated) {
        Text(
            "≈ " + stringResource(R.string.salary_estimated),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(top = 4.dp),
        )
    }
}

@Composable
private fun AmountBox(label: String, value: String, modifier: Modifier, highlight: Boolean) {
    Surface(
        modifier = modifier,
        shape = MaterialTheme.shapes.small,
        color = if (highlight) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.primaryContainer,
    ) {
        Column(Modifier.padding(horizontal = 10.dp, vertical = 6.dp)) {
            Text(label, style = MaterialTheme.typography.labelSmall)
            Text(
                "$value ${stringResource(R.string.per_month)}",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
fun NewBadge() {
    Surface(color = MaterialTheme.colorScheme.secondary, shape = MaterialTheme.shapes.extraSmall) {
        Text(
            stringResource(R.string.new_badge),
            color = MaterialTheme.colorScheme.onSecondary,
            style = MaterialTheme.typography.labelSmall,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
        )
    }
}

@Composable
fun InfoChip(text: String) {
    AssistChip(onClick = {}, label = { Text(text) })
}
