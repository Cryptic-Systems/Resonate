package com.Aetherion.Resonate.export

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Test

class OfflineMp3FileValidatorTest {
    @Test
    fun acceptsValidId3AndCbrMpeg1Layer3Frames() {
        val file = fixture()
        val result = OfflineMp3FileValidator.validate(file, 44_100, 128, 2L * 1152L)
        assertEquals(44_100, result.sampleRate)
        assertEquals(128, result.bitrateKbps)
        assertEquals(2L, result.frameCount)
        assertEquals(2L * 1152L * 1000L / 44_100L, result.durationMs)
        file.delete()
    }

    @Test
    fun rejectsWrongBitrateAndTruncatedFrame() {
        val file = fixture()
        assertInvalid { OfflineMp3FileValidator.validate(file, 44_100, 192, 2L * 1152L) }
        val bytes = file.readBytes()
        file.writeBytes(bytes.copyOf(bytes.size - 1))
        assertInvalid { OfflineMp3FileValidator.validate(file, 44_100, 128, 2L * 1152L) }
        file.delete()
    }

    @Test
    fun rejectsDurationMismatchAndInvalidId3Header() {
        val file = fixture()
        assertInvalid { OfflineMp3FileValidator.validate(file, 44_100, 128, 20_000L) }
        val bytes = file.readBytes()
        bytes[3] = 3
        file.writeBytes(bytes)
        assertInvalid { OfflineMp3FileValidator.validate(file, 44_100, 128, 2L * 1152L) }
        file.delete()
    }

    private fun fixture(): File {
        val file = File.createTempFile("resonate-mp3-validator", ".mp3")
        val id3 = byteArrayOf('I'.code.toByte(), 'D'.code.toByte(), '3'.code.toByte(), 4, 0, 0, 0, 0, 0, 0)
        // MPEG-1 Layer III, 128 kbps, 44.1 kHz, no padding, joint stereo.
        val frameHeader = byteArrayOf(0xff.toByte(), 0xfb.toByte(), 0x90.toByte(), 0xc0.toByte())
        val frameLength = 144_000 * 128 / 44_100
        file.writeBytes(id3 + frame(frameHeader, frameLength) + frame(frameHeader, frameLength))
        return file
    }

    private fun frame(header: ByteArray, frameLength: Int): ByteArray =
        header + ByteArray(frameLength - header.size)

    private fun assertInvalid(block: () -> Unit) {
        try {
            block()
            throw AssertionError("Expected MP3 validation to fail.")
        } catch (_: IllegalArgumentException) {
            // Expected.
        }
    }
}
