package com.Aetherion.Resonate.media

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DjScratchMediaExtractorWindowDecoderTest {
    @Test
    fun acceptsContiguousCodecChunksWithIntegerPtsRounding() {
        // 1024 frames at 44.1 kHz ends at a fractional microsecond.
        val expected = 100_000.0 + 1024.0 * 1_000_000.0 / 44_100.0
        assertTrue(isDjScratchPcmChunkContiguous(expected, 123_220L))
    }

    @Test
    fun rejectsGapsAndOverlappingCodecChunks() {
        val expected = 1_000_000.0
        assertFalse(isDjScratchPcmChunkContiguous(expected, 1_010_000L))
        assertFalse(isDjScratchPcmChunkContiguous(expected, 999_000L))
    }

    @Test
    fun rejectsInvalidExpectedTimestamp() {
        assertFalse(isDjScratchPcmChunkContiguous(Double.NaN, 1_000L))
        assertFalse(isDjScratchPcmChunkContiguous(Double.POSITIVE_INFINITY, 1_000L))
        assertFalse(isDjScratchPcmChunkContiguous(1_000.0, -1L))
    }
}
