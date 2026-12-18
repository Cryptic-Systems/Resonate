package com.Aetherion.Resonate.media

import androidx.media3.common.C

/**
 * AudioSink position reads are diagnostic/scratch hints, not playback authority.
 * During AudioTrack teardown or reconfiguration Media3 may temporarily have no
 * initialized tracker track; that must not turn a best-effort read into an app crash.
 */
internal object AudioSinkPositionReadPolicy {
    fun read(readPositionUs: () -> Long): Long? {
        val positionUs = try {
            readPositionUs()
        } catch (_: RuntimeException) {
            // Media3 1.5.x AudioTrackPositionTracker can assert on a null
            // AudioTrack while a sink is being reset/released.
            return null
        }
        return positionUs.takeIf { it != C.TIME_UNSET && it >= 0L }
    }
}
