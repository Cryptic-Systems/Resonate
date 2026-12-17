package com.Aetherion.Resonate.export

import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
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
                assertEquals(16, samples.size)
                for (frame in 0 until samples.size / 2) {
                    assertEquals(samples[frame * 2], samples[frame * 2 + 1])
                }
                assertTrue("Resampled signal should retain the source ramp", samples.any { it > 1_000 })
                assertTrue("Resampled signal should remain within source bounds", samples.all { it in -1_000..4_000 })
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
    fun cancellationAfterDecodedBlocksRemovesTheEntirePartialSpool() {
        val file = File.createTempFile("resonate-mid-cancelled-", ".pcm")
        var continuePreparing = true
        var deliveredBlocks = 0

        val result = OfflineTrackPreparer.prepare(
            spoolFile = file,
            targetSampleRate = 48_000,
            decode = { consume ->
                val format = OfflinePcmFormat(48_000, 2)
                assertTrue(consume(shortArrayOf(100, -100, 200, -200), format, 0L))
                deliveredBlocks++
                continuePreparing = false
                assertFalse(consume(shortArrayOf(300, -300, 400, -400), format, 83_333L))
                OfflineDecodeResult(OfflineDecodeResult.Status.CANCELLED)
            },
            shouldContinue = { continuePreparing },
        )

        assertEquals(1, deliveredBlocks)
        assertEquals(OfflineDecodeResult.Status.CANCELLED, result.status)
        assertFalse("A cancelled preparation must not leave a reusable partial spool", file.exists())
        assertTrue(result.preparedTrack == null)
    }

    @Test
    fun preparedSpoolNeverExceedsPlannedSourceWindow() {
        val file = File.createTempFile("resonate-bounded-spool-", ".pcm")
        val result = OfflineTrackPreparer.prepare(
            spoolFile = file,
            targetSampleRate = 48_000,
            maxOutputFrames = 3L,
            decode = { consume ->
                val format = OfflinePcmFormat(48_000, 2)
                assertTrue(consume(shortArrayOf(100, -100, 200, -200), format, 0L))
                assertFalse("Decoder must stop once the three-frame source window is full", consume(shortArrayOf(300, -300, 400, -400), format, 83_333L))
                OfflineDecodeResult(OfflineDecodeResult.Status.COMPLETED, decodedFrames = 4, format = format)
            },
        )
        try {
            assertEquals(OfflineDecodeResult.Status.COMPLETED, result.status)
            assertEquals(3L, result.preparedTrack?.frameCount)
            assertEquals(12L, file.length())
        } finally {
            file.delete()
        }
    }

    @Test
    fun decoderCancellationAtPlannedFrameLimitIsSuccessfulBoundedPreparation() {
        val file = File.createTempFile("resonate-early-stop-", ".pcm")
        val result = OfflineTrackPreparer.prepare(
            spoolFile = file,
            targetSampleRate = 48_000,
            maxOutputFrames = 3L,
            decode = { consume ->
                val accepted = consume(
                    ShortArray(80) { (it * 17).toShort() },
                    OfflinePcmFormat(48_000, 2),
                    0L,
                )
                assertFalse("Decoder should stop once the planned source window is ready", accepted)
                OfflineDecodeResult(OfflineDecodeResult.Status.CANCELLED)
            },
        )
        try {
            assertEquals(OfflineDecodeResult.Status.COMPLETED, result.status)
            assertEquals(3L, result.preparedTrack?.frameCount)
            assertEquals(12L, file.length())
        } finally {
            file.delete()
        }
    }

    @Test
    fun cancellationRacingWithDecoderEndOfStreamDoesNotPublishPartialTrack() {
        val file = File.createTempFile("resonate-late-cancelled-", ".pcm")
        var continuePreparing = true
        val result = OfflineTrackPreparer.prepare(
            spoolFile = file,
            targetSampleRate = 48_000,
            maxOutputFrames = 10L,
            decode = { consume ->
                assertTrue(consume(
                    shortArrayOf(100, -100, 200, -200),
                    OfflinePcmFormat(48_000, 2),
                    0L,
                ))
                // Simulate cancellation immediately after the final decoded block,
                // while the decoder is processing its EOS output.
                continuePreparing = false
                OfflineDecodeResult(
                    status = OfflineDecodeResult.Status.COMPLETED,
                    decodedFrames = 2L,
                    format = OfflinePcmFormat(48_000, 2),
                )
            },
            shouldContinue = { continuePreparing },
        )

        assertEquals(OfflineDecodeResult.Status.CANCELLED, result.status)
        assertFalse("Late cancellation must not leave a cacheable partial spool", file.exists())
        assertTrue(result.preparedTrack == null)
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
