package com.Aetherion.Resonate.export

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class OfflinePcmMixerTest {
    @Test
    fun keepsOutgoingBeforeCrossfadeAndIncomingAfter() {
        val outgoing = shortArrayOf(1000, -1000, 1000, -1000, 1000, -1000)
        val incoming = shortArrayOf(2000, -2000, 2000, -2000, 2000, -2000)

        val mixed = OfflinePcmMixer.mixStereoPcm16(
            outgoing, incoming, outputStartFrame = 0,
            crossfadeStartFrame = 1, crossfadeDurationFrames = 1,
        )
        assertEquals(1000, mixed[0].toInt())
        assertEquals(-1000, mixed[1].toInt())
        assertEquals(2000, mixed[2].toInt())
        assertEquals(-2000, mixed[3].toInt())
        assertEquals(2000, mixed[4].toInt())
        assertEquals(-2000, mixed[5].toInt())
    }

    @Test
    fun usesEqualPowerGainsAtCrossfadeMidpoint() {
        val outgoing = ShortArray(10) { 10000 }
        val incoming = ShortArray(10) { 20000 }

        val mixed = OfflinePcmMixer.mixStereoPcm16(
            outgoing, incoming, outputStartFrame = 0,
            crossfadeStartFrame = 0, crossfadeDurationFrames = 5,
        )
        assertEquals(21213.0, mixed[4].toDouble(), 1.0)
        assertEquals(21213.0, mixed[5].toDouble(), 1.0)
    }

    @Test
    fun appliesLinearAndEasedCurvesToActualPcmSamples() {
        val outgoing = ShortArray(10) { 10000 }
        val incoming = ShortArray(10) { 20000 }
        fun midpoint(curve: String): Int = OfflinePcmMixer.mixStereoPcm16(
            outgoing, incoming, outputStartFrame = 0,
            crossfadeStartFrame = 0, crossfadeDurationFrames = 5,
            crossfadeCurve = curve,
        )[4].toInt()

        assertEquals(15000, midpoint("linear"))
        assertEquals(12500, midpoint("ease_in"))
        assertEquals(17500, midpoint("ease_out"))
        assertEquals(15000, midpoint("ease_in_out"))
        assertEquals(21213, midpoint("equal_power"))
    }

    @Test
    fun rejectsUnknownCrossfadeCurve() {
        assertThrows(IllegalArgumentException::class.java) {
            OfflinePcmMixer.mixStereoPcm16(
                ShortArray(2), ShortArray(2), 0, 0, 1, "spring",
            )
        }
    }

    @Test
    fun saturatesSummedSamplesInsteadOfWrapping() {
        val outgoing = ShortArray(2) { Short.MAX_VALUE }
        val incoming = ShortArray(2) { Short.MAX_VALUE }

        val mixed = OfflinePcmMixer.mixStereoPcm16(
            outgoing, incoming, outputStartFrame = 0,
            crossfadeStartFrame = 0, crossfadeDurationFrames = 1,
        )
        assertEquals(Short.MAX_VALUE, mixed[0])
        assertEquals(Short.MAX_VALUE, mixed[1])
    }

    @Test
    fun rejectsMismatchedOrIncompleteStereoBlocks() {
        assertThrows(IllegalArgumentException::class.java) {
            OfflinePcmMixer.mixStereoPcm16(shortArrayOf(1, 2), shortArrayOf(1), 0, 0, 1)
        }
        assertThrows(IllegalArgumentException::class.java) {
            OfflinePcmMixer.mixStereoPcm16(shortArrayOf(1), shortArrayOf(1), 0, 0, 1)
        }
    }
}
