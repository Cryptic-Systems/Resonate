package com.Aetherion.Resonate.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class Media3AudioFocusPolicyTest {
    @Test
    fun levelOneUsesDeeperDuckAndRestoresOnGain() {
        val policy = Media3AudioFocusPolicy(level = 1)
        val loss = policy.onFocusLoss(
            Media3AudioFocusPolicy.Loss.DUCK,
            wasPlaying = true,
            elapsedRealtimeMs = 1_000L,
        )
        assertEquals(0.18f, loss.duckGain)
        val gain = policy.onFocusGain(2_000L, communicationActive = false)
        assertTrue(gain.restoreGain)
        assertFalse(gain.resumePlayback)
    }

    @Test
    fun levelTwoUsesModerateDuckAndDoesNotResumeAfterTransientLoss() {
        val policy = Media3AudioFocusPolicy(level = 2)
        val loss = policy.onFocusLoss(
            Media3AudioFocusPolicy.Loss.DUCK,
            wasPlaying = true,
            elapsedRealtimeMs = 1_000L,
        )
        assertEquals(0.32f, loss.duckGain)

        policy.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 2_000L,
        )
        assertFalse(policy.onFocusGain(3_000L, false).resumePlayback)
    }

    @Test
    fun levelThreeResumesAtThirtySecondsButNotAfter() {
        val atBoundary = Media3AudioFocusPolicy(level = 3)
        atBoundary.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        assertTrue(atBoundary.onFocusGain(40_000L, false).resumePlayback)

        val afterBoundary = Media3AudioFocusPolicy(level = 3)
        afterBoundary.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        assertFalse(afterBoundary.onFocusGain(40_001L, false).resumePlayback)
    }

    @Test
    fun levelFourResumesAtThreeMinutesButNotAfter() {
        val atBoundary = Media3AudioFocusPolicy(level = 4)
        atBoundary.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        assertTrue(atBoundary.onFocusGain(190_000L, false).resumePlayback)

        val afterBoundary = Media3AudioFocusPolicy(level = 4)
        afterBoundary.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        assertFalse(afterBoundary.onFocusGain(190_001L, false).resumePlayback)
    }

    @Test
    fun permanentLossNeverResumesAndManualIntentCancelsTransientResume() {
        val permanent = Media3AudioFocusPolicy(level = 4)
        permanent.onFocusLoss(
            Media3AudioFocusPolicy.Loss.PERMANENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        assertFalse(permanent.onFocusGain(11_000L, false).resumePlayback)

        val manual = Media3AudioFocusPolicy(level = 4)
        manual.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        manual.onUserTransportIntent()
        assertFalse(manual.onFocusGain(11_000L, false).resumePlayback)
    }

    @Test
    fun aNewDuckInterruptionInvalidatesAnOlderTransientResumeWindow() {
        val policy = Media3AudioFocusPolicy(level = 4)
        policy.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        val duck = policy.onFocusLoss(
            Media3AudioFocusPolicy.Loss.DUCK,
            wasPlaying = true,
            elapsedRealtimeMs = 20_000L,
        )
        assertEquals(0.32f, duck.duckGain)
        val gain = policy.onFocusGain(21_000L, communicationActive = false)
        assertTrue(gain.restoreGain)
        assertFalse(gain.resumePlayback)
    }

    @Test
    fun transientLossWhileAlreadyPausedDoesNotScheduleResume() {
        val policy = Media3AudioFocusPolicy(level = 4)
        policy.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = false,
            elapsedRealtimeMs = 10_000L,
        )
        assertFalse(policy.onFocusGain(11_000L, communicationActive = false).resumePlayback)
    }

    @Test
    fun communicationStateBlocksAutomaticResume() {
        val policy = Media3AudioFocusPolicy(level = 4)
        policy.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        assertFalse(policy.onFocusGain(20_000L, communicationActive = true).resumePlayback)
    }

    @Test
    fun settingsChangesCanDisablePendingAutomaticResume() {
        val policy = Media3AudioFocusPolicy(level = 4)
        policy.onFocusLoss(
            Media3AudioFocusPolicy.Loss.TRANSIENT,
            wasPlaying = true,
            elapsedRealtimeMs = 10_000L,
        )
        policy.updateSettings(automationEnabled = false, level = 4)
        assertFalse(policy.onFocusGain(20_000L, false).resumePlayback)
    }
}
