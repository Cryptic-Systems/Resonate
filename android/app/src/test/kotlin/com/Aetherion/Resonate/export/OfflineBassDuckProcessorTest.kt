package com.Aetherion.Resonate.export

import org.junit.Assert.assertEquals
import org.junit.Test

class OfflineBassDuckProcessorTest {
    @Test
    fun attenuatesIncomingLowFrequencyAtStartAndRecoversSmoothly() {
        val processor = OfflineBassDuckProcessor(sampleRate = 44_100, amount = 0.35, durationFrames = 4_410)
        val initial = ShortArray(2) { 10_000 }
        processor.process(initial, frames = 1, offsetFrames = 0)
        assertEquals(6_500, initial[0].toInt())
        assertEquals(6_500, initial[1].toInt())

        val later = ShortArray(2) { 10_000 }
        processor.process(later, frames = 1, offsetFrames = 4_410)
        assertEquals(10_000, later[0].toInt())
        assertEquals(10_000, later[1].toInt())
    }

    @Test
    fun preservesHighFrequencyResidualWhileDuckingLowFrequencyComponent() {
        val processor = OfflineBassDuckProcessor(sampleRate = 44_100, amount = 0.5, durationFrames = 44_100)
        val samples = ShortArray(2) { 8_000 }
        processor.process(samples, frames = 1, offsetFrames = 0)
        assertEquals(4_000, samples[0].toInt())
        assertEquals(4_000, samples[1].toInt())
    }
}
