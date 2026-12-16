package com.Aetherion.Resonate.export

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineMp3PublisherTest {
    @Test
    fun publishesOnlyAfterValidationAndMovesTemporaryFile() {
        val directory = createTempDir(prefix = "resonate-publish-")
        val temporary = File(directory, "mix.pending.mp3")
        val destination = File(directory, "mix.mp3")
        writeValidMp3(temporary)

        val published = OfflineMp3Publisher.publish(
            temporary,
            destination,
            44_100,
            128,
            2L * 1152L,
            rename = { source, target ->
                assertTrue(File(source).renameTo(File(target)))
            },
        )

        assertTrue(destination.isFile)
        assertFalse(temporary.exists())
        assertEquals(2L, published.validation.frameCount)
        directory.deleteRecursively()
    }

    @Test
    fun invalidTemporaryFileNeverReplacesExistingDestination() {
        val directory = createTempDir(prefix = "resonate-publish-invalid-")
        val temporary = File(directory, "mix.pending.mp3").apply { writeText("not an mp3") }
        val destination = File(directory, "mix.mp3").apply { writeText("previous-good-file") }

        try {
            OfflineMp3Publisher.publish(
                temporary,
                destination,
                44_100,
                128,
                2L * 1152L,
                rename = { _, _ -> throw AssertionError("Invalid output must not be moved.") },
            )
            throw AssertionError("Expected invalid MP3 to be rejected.")
        } catch (_: IllegalArgumentException) {
            // Expected.
        }

        assertEquals("previous-good-file", destination.readText())
        assertTrue(temporary.exists())
        directory.deleteRecursively()
    }

    private fun writeValidMp3(file: File) {
        val id3 = byteArrayOf('I'.code.toByte(), 'D'.code.toByte(), '3'.code.toByte(), 4, 0, 0, 0, 0, 0, 0)
        val header = byteArrayOf(0xff.toByte(), 0xfb.toByte(), 0x90.toByte(), 0xc0.toByte())
        val frameLength = 144_000 * 128 / 44_100
        val frame = header + ByteArray(frameLength - header.size)
        file.writeBytes(id3 + frame + frame)
    }
}
