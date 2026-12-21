package com.Aetherion.Resonate.export

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class OfflinePcmSfxMixerTest {
    @Test
    fun zeroFadeDurationsPreserveLegacyConstantGain() {
        val output = ShortArray(8)
        OfflinePcmSfxMixer.mixInto(
            output = output,
            outputStartFrame = 0L,
            cueStartFrame = 0L,
            cueStereoPcm16 = ShortArray(8) { 10_000 },
            gain = 0.1,
        )
        repeat(4) { assertFrame(output, it, 1_000) }
    }

    @Test
    fun fadeInStartsAtSilenceAndReachesConfiguredGain() {
        val output = ShortArray(8)
        val cue = ShortArray(8) { 10_000 }

        OfflinePcmSfxMixer.mixInto(
            output = output,
            outputStartFrame = 0L,
            cueStartFrame = 0L,
            cueStereoPcm16 = cue,
            gain = 0.1,
            fadeInFrames = 2L,
        )

        assertFrame(output, 0, 0)
        assertFrame(output, 1, 500)
        assertFrame(output, 2, 1_000)
        assertFrame(output, 3, 1_000)
    }

    @Test
    fun fadeOutMatchesTheEditorEnvelopeThroughTheCueEnd() {
        val output = ShortArray(8)
        val cue = ShortArray(8) { 10_000 }

        OfflinePcmSfxMixer.mixInto(
            output = output,
            outputStartFrame = 0L,
            cueStartFrame = 0L,
            cueStereoPcm16 = cue,
            gain = 0.1,
            fadeOutFrames = 2L,
        )

        assertFrame(output, 0, 1_000)
        assertFrame(output, 1, 1_000)
        assertFrame(output, 2, 1_000)
        assertFrame(output, 3, 500)
    }

    @Test
    fun fadesRemainSampleAccurateWhenCueOverlapsAPartialOutputBlock() {
        val output = ShortArray(4)
        val cue = ShortArray(8) { 10_000 }

        OfflinePcmSfxMixer.mixInto(
            output = output,
            outputStartFrame = 1L,
            cueStartFrame = 0L,
            cueStereoPcm16 = cue,
            gain = 0.1,
            fadeInFrames = 2L,
            fadeOutFrames = 2L,
        )

        assertFrame(output, 0, 500)
        assertFrame(output, 1, 1_000)
    }

    @Test
    fun rejectsFadeDurationsLongerThanTheCue() {
        assertThrows(IllegalArgumentException::class.java) {
            OfflinePcmSfxMixer.mixInto(
                output = ShortArray(4),
                outputStartFrame = 0L,
                cueStartFrame = 0L,
                cueStereoPcm16 = ShortArray(4),
                gain = 0.1,
                fadeInFrames = 2L,
                fadeOutFrames = 1L,
            )
        }
    }

    private fun assertFrame(pcm: ShortArray, frame: Int, expected: Int) {
        assertEquals(expected, pcm[frame * 2].toInt())
        assertEquals(expected, pcm[frame * 2 + 1].toInt())
    }
}
