package com.Aetherion.Resonate.media

import org.junit.Assert.assertEquals
import org.junit.Test

class Media3TransitionPreviewSfxEnvelopeTest {
    @Test
    fun previewWaitsForPendingOrActiveSfxTailAfterMusicCompletes() {
        assertEquals(false, Media3TransitionPreviewSfxEnvelope.shouldKeepPreviewAlive(true, false, false))
        assertEquals(true, Media3TransitionPreviewSfxEnvelope.shouldKeepPreviewAlive(true, true, false))
        assertEquals(true, Media3TransitionPreviewSfxEnvelope.shouldKeepPreviewAlive(true, false, true))
        assertEquals(true, Media3TransitionPreviewSfxEnvelope.shouldKeepPreviewAlive(false, false, false))
    }

    @Test
    fun fadeInStartsSilentAndReachesRequestedGain() {
        assertEquals(0.0, Media3TransitionPreviewSfxEnvelope.gain(0, 1000, 0.08, 200, 200), 0.000001)
        assertEquals(0.08, Media3TransitionPreviewSfxEnvelope.gain(200, 1000, 0.08, 200, 200), 0.000001)
    }

    @Test
    fun fadeOutReachesSilenceAtSampleEnd() {
        assertEquals(0.04, Media3TransitionPreviewSfxEnvelope.gain(900, 1000, 0.08, 0, 200), 0.000001)
        assertEquals(0.0, Media3TransitionPreviewSfxEnvelope.gain(1000, 1000, 0.08, 0, 200), 0.000001)
    }

    @Test
    fun elapsedTimeIsClampedAndZeroFadesKeepConstantGain() {
        assertEquals(0.065, Media3TransitionPreviewSfxEnvelope.gain(-50, 1000, 0.065, 0, 0), 0.000001)
        assertEquals(0.065, Media3TransitionPreviewSfxEnvelope.gain(1500, 1000, 0.065, 0, 0), 0.000001)
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsFadeLongerThanTheSample() {
        Media3TransitionPreviewSfxEnvelope.gain(0, 1000, 0.08, 1001, 0)
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsOverlappingFadesThatConsumeMoreThanTheSample() {
        Media3TransitionPreviewSfxEnvelope.gain(0, 1000, 0.08, 600, 500)
    }
}
