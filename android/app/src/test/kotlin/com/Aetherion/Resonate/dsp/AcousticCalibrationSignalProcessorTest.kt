package com.Aetherion.Resonate.dsp

import kotlin.math.PI
import kotlin.math.sin
import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AcousticCalibrationSignalProcessorTest {
    @Test
    fun generatedToneIsBoundedAndFadesAtBothEnds() {
        val tone = AcousticCalibrationSignalProcessor.createTone(1000f, 48000, 4800)
        assertEquals(4800, tone.size)
        assertEquals(0, tone.first().toInt())
        assertEquals(0, tone.last().toInt())
        assertTrue(tone.maxOf { kotlin.math.abs(it.toInt()) } <= 4000)
    }

    @Test
    fun goertzelMeasurementFindsInjectedTone() {
        val sampleRate = 48000
        val frequency = 1000f
        val samples = ShortArray(12000) { index ->
            (sin(2.0 * PI * frequency * index / sampleRate) * 0.1 * Short.MAX_VALUE).toInt().toShort()
        }
        val measured = AcousticCalibrationSignalProcessor.measureToneDbfs(samples, sampleRate, frequency)
        assertNotNull(measured)
        assertTrue(measured in -24f..-10f)
        assertTrue(AcousticCalibrationSignalProcessor.confidence(samples, sampleRate, frequency) >= 0.5f)
    }

    @Test
    fun rejectsSilenceAndOutOfNyquistTone() {
        val silence = ShortArray(4096)
        assertNull(AcousticCalibrationSignalProcessor.measureToneDbfs(silence, 48000, 1000f))
        assertNull(AcousticCalibrationSignalProcessor.measureToneDbfs(silence, 48000, 22000f))
    }

    @Test
    fun relativeLevelsAreCenteredAndValidated() {
        val result = AcousticCalibrationSignalProcessor.relativeBandLevelsDb(
            floatArrayOf(-20f, -22f, -24f, -26f, -28f, -30f, -32f, -34f)
        )
        assertNotNull(result)
        assertEquals(0f, result.average().toFloat(), 1e-5f)
        assertNull(AcousticCalibrationSignalProcessor.relativeBandLevelsDb(floatArrayOf(0f, 1f)))
    }
}
