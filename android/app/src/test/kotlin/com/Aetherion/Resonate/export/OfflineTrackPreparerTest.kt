package com.Aetherion.Resonate.export

import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineTrackPreparerTest {
    @Test
    fun preparesDecodedBlocksIntoNormalizedDiskBackedStereoPcm() {
        val file = File.createTempFile("resonate-prepared-", ".pcm")
        val sourceFormat = OfflinePcmFormat(sampleRate = 24_000, channels = 1)

        val result = OfflineTrackPreparer.prepare(
            spoolFile = file,
            targetSampleRate = 48_000,
            decode = { consume ->
                assertTrue(consume(shortArrayOf(0, 1_000), sourceFormat, 0L))
                assertTrue(consume(shortArrayOf(2_000, 3_000), sourceFormat, 83_333L))
                OfflineDecodeResult(
                    status = OfflineDecodeResult.Status.COMPLETED,
                    decodedFrames = 4,
                    format = sourceFormat,
                )
            },
        )

        try {
            assertEquals(OfflineDecodeResult.Status.COMPLETED, result.status)
            val prepared = result.preparedTrack
            assertNotNull(prepared)
            assertEquals(8L, prepared!!.frameCount)
            assertEquals(48_000, prepared.sampleRate)
            RandomAccessFile(file, "r").use { input ->
                val bytes = ByteArray(8 * 2 * Short.SIZE_BYTES)
                input.readFully(bytes)
                val view = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                val samples = ShortArray(view.remaining())
                view.get(samples)
                assertArrayEquals(
                    shortArrayOf(
                        0, 0, 500, 500, 1_000, 1_000, 1_500, 1_500,
                        2_000, 2_000, 2_500, 2_500, 3_000, 3_000, 3_000, 3_000,
                    ),
                    samples,
                )
            }
        } finally {
            file.delete()
        }
    }

    @Test
    fun cancellationRemovesPartialSpoolFile() {
        val file = File.createTempFile("resonate-cancelled-", ".pcm")
        val result = OfflineTrackPreparer.prepare(
            spoolFile = file,
            targetSampleRate = 48_000,
            decode = { consume ->
                val accepted = consume(
                    shortArrayOf(1, 2),
                    OfflinePcmFormat(48_000, 1),
                    0L,
                )
                assertFalse(accepted)
                OfflineDecodeResult(OfflineDecodeResult.Status.CANCELLED)
            },
            shouldContinue = { false },
        )

        assertEquals(OfflineDecodeResult.Status.CANCELLED, result.status)
        assertFalse(file.exists())
    }

    @Test
    fun failedDecodeDoesNotPublishPartialTrack() {
        val file = File.createTempFile("resonate-failed-", ".pcm")
        val result = OfflineTrackPreparer.prepare(
            spoolFile = file,
            targetSampleRate = 44_100,
            decode = {
                OfflineDecodeResult(
                    status = OfflineDecodeResult.Status.FAILED,
                    detail = "synthetic decoder failure",
                )
            },
        )

        assertEquals(OfflineDecodeResult.Status.FAILED, result.status)
        assertFalse(file.exists())
    }
}
