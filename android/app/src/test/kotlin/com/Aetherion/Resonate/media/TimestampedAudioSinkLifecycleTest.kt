package com.Aetherion.Resonate.media

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TimestampedAudioSinkLifecycleTest {
    @Test
    fun normalResetCanBeReactivatedByConfigure() {
        val lifecycle = TimestampedAudioSinkLifecycle()
        assertTrue(lifecycle.canReadPosition())

        lifecycle.onReset()
        assertFalse(lifecycle.canReadPosition())

        lifecycle.onConfigure()
        assertTrue(lifecycle.canReadPosition())
    }

    @Test
    fun retiredSinkCannotBeRevivedByLateConfigureOrReset() {
        val lifecycle = TimestampedAudioSinkLifecycle()
        lifecycle.retire()

        assertFalse(lifecycle.canReadPosition())
        lifecycle.onConfigure()
        lifecycle.onReset()
        assertFalse(lifecycle.canReadPosition())
    }
}
