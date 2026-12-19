package com.Aetherion.Resonate.export

import java.io.File
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class OfflinePcmSpoolTest {
    @Test
    fun appendsAndReadsStereoFramesAtExactOffsets() {
        val file = File.createTempFile("resonate-pcm-", ".raw")
        try {
            OfflinePcmSpool(file).use { spool ->
                spool.appendStereoPcm16(shortArrayOf(1, -1, 2, -2))
                spool.appendStereoPcm16(shortArrayOf(3, -3, 4, -4))

                assertEquals(4L, spool.frameCount)
                assertArrayEquals(shortArrayOf(2, -2, 3, -3), spool.readFrames(1, 2))
                assertArrayEquals(shortArrayOf(4, -4), spool.readFrames(3, 1))
            }
        } finally {
            file.delete()
        }
    }

    @Test
    fun readsZeroPaddingPastEndOfTrack() {
        val file = File.createTempFile("resonate-pcm-", ".raw")
        try {
            OfflinePcmSpool(file).use { spool ->
                spool.appendStereoPcm16(shortArrayOf(10, -10, 20, -20))
                assertArrayEquals(
                    shortArrayOf(20, -20, 0, 0, 0, 0),
                    spool.readFrames(1, 3),
                )
                assertArrayEquals(shortArrayOf(0, 0, 0, 0), spool.readFrames(9, 2))
            }
        } finally {
            file.delete()
        }
    }

    @Test
    fun rejectsPartialStereoFramesAndInvalidReadRanges() {
        val file = File.createTempFile("resonate-pcm-", ".raw")
        try {
            OfflinePcmSpool(file).use { spool ->
                assertThrows(IllegalArgumentException::class.java) {
                    spool.appendStereoPcm16(shortArrayOf(1, 2, 3))
                }
                assertThrows(IllegalArgumentException::class.java) {
                    spool.readFrames(-1, 1)
                }
                assertThrows(IllegalArgumentException::class.java) {
                    spool.readFrames(0, -1)
                }
            }
        } finally {
            file.delete()
        }
    }
}
