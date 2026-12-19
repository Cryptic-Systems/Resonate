package com.Aetherion.Resonate.dsp

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineDspConfigurationTest {
    @Test
    fun parsesParametricEqPreampLimiterAndDitherSnapshot() {
        val config = OfflineDspConfiguration.fromJson(
            """{
                "masterEnabled":true,
                "eqEnabled":true,
                "parametricEqBands":[
                    {"frequencyHz":80.0,"gainDb":3.0,"q":1.2,"type":1},
                    {"frequencyHz":1200.0,"gainDb":-2.0,"q":4.3,"type":0}
                ],
                "preampDb":-6.0,
                "limiterEnabled":true,
                "limiterMode":2,
                "limiterThresholdDb":-2.0,
                "limiterReleaseMs":100.0,
                "limiterAttackMs":0.5,
                "limiterLookaheadMs":3.0,
                "limiterKneeDb":2.0,
                "limiterHighCeilingDb":-1.0,
                "limiterLowCeilingDb":-1.5,
                "crossoverHz":110.0,
                "ditherEnabled":true,
                "ditherMode":2
            }""".trimIndent(),
        )
        assertTrue(config.processingEnabled)
        assertTrue(config.eqEnabled)
        assertEquals(listOf(80f, 1200f), config.frequenciesHz.toList())
        assertEquals(listOf(3f, -2f), config.gainsDb.toList())
        assertEquals(listOf(1.2f, 4.3f), config.qs.toList())
        assertEquals(listOf(1, 0), config.types.toList())
        assertEquals(0.5011872, config.preampLinear, 0.00001)
        assertEquals(2, config.limiterMode)
        assertEquals(-2f, config.limiterThresholdDb)
        assertEquals(-1f, config.limiterHighCeilingDb)
        assertEquals(-1.5f, config.limiterLowCeilingDb)
        assertTrue(config.ditherEnabled)
        assertEquals(2, config.ditherMode)
    }

    @Test
    fun migratesGraphicEqGainsToKnownCenterFrequencies() {
        val config = OfflineDspConfiguration.fromJson(
            """{"eqBandGainsDb":[1.5,-2.0,0.0]}""",
        )
        assertEquals(listOf(20f, 25f, 32f), config.frequenciesHz.toList())
        assertEquals(listOf(1.5f, -2f, 0f), config.gainsDb.toList())
        assertEquals(listOf(4.3f, 4.3f, 4.3f), config.qs.toList())
    }

    @Test
    fun rejectsOutOfRangeAndMalformedDspValues() {
        val invalidSnapshots = listOf(
            """{"preampDb":6.1}""",
            """{"limiterThresholdDb":-25.0}""",
            """{"parametricEqBands":[{"frequencyHz":1000,"gainDb":0,"q":0.01,"type":0}]}""",
            """{"parametricEqBands":[{"frequencyHz":1000,"gainDb":0,"q":1,"type":8}]}""",
            """{"ditherEnabled":"yes"}""",
            """{"eqBandGainsDb":[0,"bad"]}""",
        )
        invalidSnapshots.forEach { raw ->
            var rejected = false
            try { OfflineDspConfiguration.fromJson(raw) }
            catch (_: IllegalArgumentException) { rejected = true }
            assertTrue("Expected invalid DSP snapshot to be rejected: $raw", rejected)
        }
    }

    @Test
    fun defaultsToDeterministicSafeOfflineProcessing() {
        val config = OfflineDspConfiguration.fromJson("{}")
        assertTrue(config.processingEnabled)
        assertTrue(config.eqEnabled)
        assertTrue(config.limiterEnabled)
        assertFalse(config.ditherEnabled)
        assertEquals(1.0, config.preampLinear, 0.000001)
        assertEquals(0, config.frequenciesHz.size)
    }
}
