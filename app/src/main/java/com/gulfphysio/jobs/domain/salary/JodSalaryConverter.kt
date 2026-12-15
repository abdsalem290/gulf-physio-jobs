package com.gulfphysio.jobs.domain.salary

/**
 * Converts Gulf salaries to Jordanian Dinars and applies the 5,000 JOD monthly floor.
 *
 * Rates are expressed as "JOD per 1 unit of currency" and come from the backend's daily FX fetch.
 * When no fresh rate is available the peg-based fallbacks below are used (JOD, QAR, AED, SAR and
 * OMR, BHD are all pegged to USD; KWD is basket-pegged, so its fallback is approximate).
 */
class JodSalaryConverter(rates: Map<String, Double> = emptyMap()) {

    private val jodPerUnit: Map<String, Double> =
        FALLBACK_JOD_PER_UNIT + rates.filterValues { it > 0.0 }.mapKeys { it.key.uppercase() }

    fun rateFor(currency: String): Double? = jodPerUnit[currency.uppercase()]

    fun toJod(amount: Double, currency: String): Double? = rateFor(currency)?.let { amount * it }

    /** The 5,000 JOD floor expressed in [currency], e.g. ≈ 2,165 KWD. */
    fun thresholdIn(currency: String): Double? = rateFor(currency)?.let { MIN_MONTHLY_JOD / it }

    fun meetsThreshold(totalMonthlyJod: Double?): Boolean =
        totalMonthlyJod != null && totalMonthlyJod + EPSILON >= MIN_MONTHLY_JOD

    /** Sums base + allowances (housing, transport, academic…) and converts the total to JOD. */
    fun totalPackageJod(baseMonthly: Double?, allowancesMonthly: Map<String, Double>, currency: String): Double? {
        val total = (baseMonthly ?: 0.0) + allowancesMonthly.values.sum()
        if (total <= 0.0) return null
        return toJod(total, currency)
    }

    companion object {
        const val MIN_MONTHLY_JOD = 5_000.0
        private const val EPSILON = 0.5

        val FALLBACK_JOD_PER_UNIT: Map<String, Double> = mapOf(
            "JOD" to 1.0,
            "USD" to 0.709,
            "KWD" to 2.309,   // 5,000 JOD ≈ 2,165 KWD
            "QAR" to 0.19478, // 5,000 JOD ≈ 25,670 QAR
            "AED" to 0.19305, // 5,000 JOD ≈ 25,900 AED
            "SAR" to 0.18904, // 5,000 JOD ≈ 26,450 SAR
            "OMR" to 1.8416,  // 5,000 JOD ≈ 2,715 OMR
            "BHD" to 1.8857,  // 5,000 JOD ≈ 2,652 BHD
        )

        val GULF_CURRENCIES = listOf("KWD", "QAR", "AED", "SAR", "OMR", "BHD")
    }
}
