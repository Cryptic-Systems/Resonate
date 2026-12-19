package com.Aetherion.Resonate.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class Media3SeekPolicyTest {
    @Test
    fun rejectsNegativeAndNonSeekableRequests() {
        assertNull(Media3SeekPolicy.resolve(-1L, 120_000L, true))
        assertNull(Media3SeekPolicy.resolve(5_000L, 120_000L, false))
    }

    @Test
    fun clampsSeekToKnownDuration() {
        assertEquals(120_000L, Media3SeekPolicy.resolve(150_000L, 120_000L, true))
        assertEquals(45_000L, Media3SeekPolicy.resolve(45_000L, 120_000L, true))
    }

    @Test
    fun permitsSeekableMediaWithUnknownDuration() {
        assertEquals(150_000L, Media3SeekPolicy.resolve(150_000L, null, true))
    }

    @Test
    fun rejectsInvalidDuration() {
        assertNull(Media3SeekPolicy.resolve(1_000L, -1L, true))
    }
}
