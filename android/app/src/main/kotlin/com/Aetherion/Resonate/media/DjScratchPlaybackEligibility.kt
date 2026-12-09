package com.Aetherion.Resonate.media

import androidx.media3.common.Player

/**
 * Scratch controls remain valid while Media3 is buffering for an underrun as
 * long as playback is still requested. A transient isPlaying=false must not
 * invalidate the active platter gesture; a real pause, idle or ended player
 * still rejects new controls.
 */
internal fun canAcceptDjScratchControl(
    playWhenReady: Boolean,
    playbackState: Int,
): Boolean = playWhenReady &&
    playbackState != Player.STATE_IDLE &&
    playbackState != Player.STATE_ENDED
