package com.Aetherion.Resonate.media

import androidx.media3.common.Player
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DjScratchPlaybackEligibilityTest {
    @Test
    fun keepsGestureEligibleWhilePlaybackIsBuffering() {
        assertTrue(canAcceptDjScratchControl(
            playWhenReady = true,
            playbackState = Player.STATE_BUFFERING,
        ))
    }

    @Test
    fun acceptsReadyPlaybackAndRejectsAnActualPause() {
        assertTrue(canAcceptDjScratchControl(
            playWhenReady = true,
            playbackState = Player.STATE_READY,
        ))
        assertFalse(canAcceptDjScratchControl(
            playWhenReady = false,
            playbackState = Player.STATE_READY,
        ))
    }

    @Test
    fun rejectsIdleAndEndedPlayersEvenWhenPlaybackWasRequested() {
        assertFalse(canAcceptDjScratchControl(
            playWhenReady = true,
            playbackState = Player.STATE_IDLE,
        ))
        assertFalse(canAcceptDjScratchControl(
            playWhenReady = true,
            playbackState = Player.STATE_ENDED,
        ))
    }
}
