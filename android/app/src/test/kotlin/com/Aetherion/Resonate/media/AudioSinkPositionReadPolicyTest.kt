package com.Aetherion.Resonate.media

import androidx.media3.common.C
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AudioSinkPositionReadPolicyTest {
    @Test
    fun preservesValidPosition() {
        assertEquals(123_456L, AudioSinkPositionReadPolicy.read { 123_456L })
    }

    @Test
    fun rejectsUnsetAndNegativePositions() {
        assertNull(AudioSinkPositionReadPolicy.read { C.TIME_UNSET })
        assertNull(AudioSinkPositionReadPolicy.read { -1L })
    }

    @Test
    fun trackerRuntimeFailureIsNonFatal() {
        assertNull(AudioSinkPositionReadPolicy.read {
            throw NullPointerException("Media3 tracker has no initialized AudioTrack")
        })
        assertNull(AudioSinkPositionReadPolicy.read {
            throw IllegalStateException("AudioTrack is being reset")
        })
    }
}
