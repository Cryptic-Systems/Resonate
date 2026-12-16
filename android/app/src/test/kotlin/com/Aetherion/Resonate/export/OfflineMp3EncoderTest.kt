package com.Aetherion.Resonate.export

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineMp3EncoderTest {
    private class FakeNativeApi : OfflineMp3Encoder.NativeApi {
        var destroyed = 0
        var encodedFrames = 0
        var finished = 0
        override fun create(sampleRate: Int, bitrateKbps: Int): Long {
            assertEquals(48_000, sampleRate)
            assertEquals(192, bitrateKbps)
            return 41L
        }
        override fun encode(handle: Long, interleavedStereoPcm16: ShortArray): ByteArray {
            assertEquals(41L, handle)
            encodedFrames += interleavedStereoPcm16.size / 2
            return byteArrayOf(0x11, 0x22)
        }
        override fun finish(handle: Long): ByteArray {
            assertEquals(41L, handle)
            finished++
            return byteArrayOf(0x33, 0x44)
        }
        override fun destroy(handle: Long) {
            assertEquals(41L, handle)
            destroyed++
        }
    }

    private fun metadata() = OfflineId3Tag.Metadata(
        title = "Test Mix",
        artists = listOf("Artist"),
        album = "Resonate",
        trackListing = listOf("Artist - Track"),
    )

    @Test
    fun streamsBlocksAndFinalizesExactlyOnce() {
        val file = File.createTempFile("resonate-mp3-test", ".mp3")
        file.delete()
        val native = FakeNativeApi()
        val encoder = OfflineMp3Encoder.open(file, metadata(), 48_000, 192, native)

        encoder.encodeBlock(ShortArray(2048 * 2))
        encoder.encodeBlock(ShortArray(1024 * 2))
        encoder.finish()
        encoder.close()
        encoder.close()

        assertEquals(3072, native.encodedFrames)
        assertEquals(1, native.finished)
        assertEquals(1, native.destroyed)
        assertEquals(OfflineMp3Encoder.State.CLOSED, encoder.state)
        assertTrue(file.isFile)
        val bytes = file.readBytes()
        assertEquals("ID3", String(bytes, 0, 3, Charsets.US_ASCII))
        assertTrue(bytes.takeLast(4).toByteArray().contentEquals(byteArrayOf(0x33, 0x44, 0x11, 0x22)) ||
            bytes.takeLast(4).toByteArray().contentEquals(byteArrayOf(0x11, 0x22, 0x33, 0x44)))
        file.delete()
    }

    @Test
    fun abortDeletesPartialOutputAndDestroysHandleOnce() {
        val file = File.createTempFile("resonate-mp3-abort", ".mp3")
        file.delete()
        val native = FakeNativeApi()
        val encoder = OfflineMp3Encoder.open(file, metadata(), 48_000, 192, native)
        encoder.encodeBlock(ShortArray(512 * 2))
        encoder.abort()
        encoder.close()

        assertFalse(file.exists())
        assertEquals(1, native.destroyed)
        assertEquals(OfflineMp3Encoder.State.CLOSED, encoder.state)
    }

    @Test
    fun rejectsInvalidStereoBlocksAndEmptyFinalization() {
        val file = File.createTempFile("resonate-mp3-invalid", ".mp3")
        file.delete()
        val native = FakeNativeApi()
        val encoder = OfflineMp3Encoder.open(file, metadata(), 48_000, 192, native)
        try {
            encoder.encodeBlock(shortArrayOf(1))
            throw AssertionError("Expected incomplete stereo frame rejection.")
        } catch (_: IllegalArgumentException) {
            // Expected.
        }
        try {
            encoder.finish()
            throw AssertionError("Expected empty stream rejection.")
        } catch (_: IllegalArgumentException) {
            // Expected.
        }
        encoder.abort()
        encoder.close()
        assertEquals(1, native.destroyed)
    }
}
