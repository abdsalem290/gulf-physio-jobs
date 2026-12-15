package com.gulfphysio.jobs.util

import android.content.Context
import com.gulfphysio.jobs.R
import com.gulfphysio.jobs.domain.model.AcademicRank
import com.gulfphysio.jobs.domain.model.GulfCountry
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/** Locale-aware number, currency and date formatting for English (LTR) and Arabic (RTL). */
object Formatters {

    private val arabicCurrency = mapOf(
        "JOD" to "د.أ",
        "KWD" to "د.ك",
        "QAR" to "ر.ق",
        "AED" to "د.إ",
        "SAR" to "ر.س",
        "OMR" to "ر.ع.",
        "BHD" to "د.ب",
        "USD" to "$",
    )

    fun isArabic(locale: Locale) = locale.language == "ar"

    fun number(value: Double, locale: Locale, decimals: Int = 0): String =
        NumberFormat.getNumberInstance(locale).apply {
            maximumFractionDigits = decimals
            minimumFractionDigits = decimals
            isGroupingUsed = true
        }.format(value)

    fun currencyLabel(code: String, locale: Locale): String =
        if (isArabic(locale)) arabicCurrency[code.uppercase()] ?: code else code.uppercase()

    /** "JOD 5,120" in English, "٥٬١٢٠ د.أ" in Arabic. */
    fun money(amount: Double, currency: String, locale: Locale): String {
        val n = number(amount, locale, if (currency.uppercase() in setOf("KWD", "OMR", "BHD", "JOD") && amount < 100) 2 else 0)
        val label = currencyLabel(currency, locale)
        return if (isArabic(locale)) "$n $label" else "$label $n"
    }

    fun date(date: LocalDate, locale: Locale): String =
        DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).format(date)

    fun dateTime(epochMillis: Long, locale: Locale, zone: ZoneId = ZoneId.systemDefault()): String =
        DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
            .withLocale(locale)
            .format(Instant.ofEpochMilli(epochMillis).atZone(zone))

    fun dateTime(value: ZonedDateTime, locale: Locale): String =
        DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
            .withLocale(locale)
            .format(value.withZoneSameInstant(ZoneId.systemDefault()))
}

fun Context.countryName(country: GulfCountry): String = getString(
    when (country) {
        GulfCountry.KW -> R.string.country_kw
        GulfCountry.QA -> R.string.country_qa
        GulfCountry.AE -> R.string.country_ae
        GulfCountry.SA -> R.string.country_sa
        GulfCountry.OM -> R.string.country_om
        GulfCountry.BH -> R.string.country_bh
    },
)

fun AcademicRank.labelRes(): Int = when (this) {
    AcademicRank.ASSISTANT -> R.string.rank_assistant
    AcademicRank.ASSOCIATE -> R.string.rank_associate
    AcademicRank.FULL -> R.string.rank_full
}

fun GulfCountry.labelRes(): Int = when (this) {
    GulfCountry.KW -> R.string.country_kw
    GulfCountry.QA -> R.string.country_qa
    GulfCountry.AE -> R.string.country_ae
    GulfCountry.SA -> R.string.country_sa
    GulfCountry.OM -> R.string.country_om
    GulfCountry.BH -> R.string.country_bh
}
