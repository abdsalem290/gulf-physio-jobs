package com.gulfphysio.jobs

import com.gulfphysio.jobs.domain.salary.JodSalaryConverter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class JodSalaryConverterTest {
    private val c = JodSalaryConverter()

    @Test fun thresholdsMatchSpec() {
        assertEquals(2165.0, c.thresholdIn("KWD")!!, 5.0)
        assertEquals(25670.0, c.thresholdIn("QAR")!!, 30.0)
        assertEquals(25900.0, c.thresholdIn("AED")!!, 30.0)
        assertEquals(26450.0, c.thresholdIn("SAR")!!, 30.0)
        assertEquals(2715.0, c.thresholdIn("OMR")!!, 5.0)
    }

    @Test fun packageIncludesAllowances() {
        // 20,000 AED base + 6,000 housing + 1,000 transport = 27,000 AED ≈ 5,212 JOD → passes
        val jod = c.totalPackageJod(20_000.0, mapOf("housing" to 6_000.0, "transport" to 1_000.0), "AED")!!
        assertTrue(c.meetsThreshold(jod))
        // Base alone fails
        assertFalse(c.meetsThreshold(c.toJod(20_000.0, "AED")))
    }

    @Test fun liveRatesOverrideFallback() {
        val live = JodSalaryConverter(mapOf("KWD" to 2.5))
        assertEquals(2000.0, live.thresholdIn("KWD")!!, 0.01)
    }
}
