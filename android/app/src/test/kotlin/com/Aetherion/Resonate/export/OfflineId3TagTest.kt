package com.Aetherion.Resonate.export

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineId3TagTest {
    @Test
    fun writesUtf8Id3v24HeaderAndTrackListing() {
        val tag = OfflineId3Tag.encode(
            OfflineId3Tag.Metadata(
                title = "Night Drive – Live Mix",
                artists = listOf("Artist One", "Artist Two"),
                album = "Resonate Mixes",
                trackListing = listOf("Artist One - Track A", "Artist Two - Track B"),
            ),
        )

        assertEquals("ID3", String(tag, 0, 3, Charsets.US_ASCII))
        assertEquals(4, tag[3].toInt())
        assertEquals(0, tag[4].toInt())
        val payloadSize = decodeSyncSafe(tag, 6)
        assertEquals(tag.size - 10, payloadSize)

        val frameIds = mutableListOf<String>()
        var offset = 10
        while (offset < tag.size) {
            val id = String(tag, offset, 4, Charsets.US_ASCII)
            frameIds += id
            val frameSize = decodeSyncSafe(tag, offset + 4)
            val contentOffset = offset + 10
            assertEquals(3, tag[contentOffset].toInt())
            offset = contentOffset + frameSize
        }
        assertEquals(listOf("TIT2", "TPE1", "TALB", "TENC", "TXXX"), frameIds)
        assertEquals(tag.size, offset)
        assertTrue(String(tag, Charsets.ISO_8859_1).contains("TRACKLISTING"))
        assertTrue(String(tag, Charsets.UTF_8).contains("Night Drive – Live Mix"))
        assertTrue(String(tag, Charsets.UTF_8).contains("Artist Two - Track B"))
    }

    @Test
    fun rejectsIncompleteMetadata() {
        try {
            OfflineId3Tag.encode(
                OfflineId3Tag.Metadata("", emptyList(), "", emptyList()),
            )
            throw AssertionError("Expected incomplete metadata to be rejected.")
        } catch (_: IllegalArgumentException) {
            // Expected.
        }
    }

    @Test
    fun rejectsControlCharactersThatCanCorruptId3TextFrames() {
        val valid = OfflineId3Tag.Metadata(
            title = "Night Drive",
            artists = listOf("Artist One"),
            album = "Resonate Mixes",
            trackListing = listOf("Artist One - Track A"),
        )
        val invalidValues = listOf("bad\\u0000text", "bad\\ntext", "bad\\u007ftext")
        invalidValues.forEach { invalid ->
            val invalidTitle = valid.copy(title = invalid)
            try {
                OfflineId3Tag.encode(invalidTitle)
                throw AssertionError("Expected unsafe title to be rejected.")
            } catch (_: IllegalArgumentException) {
                // Expected.
            }
            val invalidTrack = valid.copy(trackListing = listOf(invalid))
            try {
                OfflineId3Tag.encode(invalidTrack)
                throw AssertionError("Expected unsafe track listing entry to be rejected.")
            } catch (_: IllegalArgumentException) {
                // Expected.
            }
        }
    }

    private fun decodeSyncSafe(bytes: ByteArray, offset: Int): Int =
        ((bytes[offset].toInt() and 0x7f) shl 21) or
            ((bytes[offset + 1].toInt() and 0x7f) shl 14) or
            ((bytes[offset + 2].toInt() and 0x7f) shl 7) or
            (bytes[offset + 3].toInt() and 0x7f)

}
