package com.Aetherion.Resonate.export

/**
 * Minimal ID3v2.4 UTF-8 metadata writer for the offline MP3 export pipeline.
 * The tag is emitted before the MPEG audio stream; encoder delay/Xing data stays
 * in the encoder-owned first MPEG frame and is never overwritten by metadata.
 */
internal object OfflineId3Tag {
    data class Metadata(
        val title: String,
        val artists: List<String>,
        val album: String,
        val trackListing: List<String>,
        val encoder: String = "Resonate",
    )

    fun encode(metadata: Metadata): ByteArray {
        require(metadata.title.isNotBlank()) { "Mix title is required." }
        require(metadata.album.isNotBlank()) { "Mix album name is required." }
        require(metadata.artists.isNotEmpty() && metadata.artists.all(String::isNotBlank)) {
            "At least one non-empty artist is required."
        }
        require(metadata.trackListing.isNotEmpty() && metadata.trackListing.all(String::isNotBlank)) {
            "Track listing must contain non-empty entries."
        }

        val frames = buildList {
            add(textFrame("TIT2", metadata.title))
            add(textFrame("TPE1", metadata.artists.joinToString("; ")))
            add(textFrame("TALB", metadata.album))
            add(textFrame("TENC", metadata.encoder))
            add(userTextFrame("TRACKLISTING", metadata.trackListing.joinToString("\n")))
        }
        val payload = frames.fold(ByteArray(0)) { acc, frame -> acc + frame }
        require(payload.size <= MAX_TAG_BYTES) { "ID3 metadata exceeds the supported tag size." }
        val header = byteArrayOf(
            'I'.code.toByte(), 'D'.code.toByte(), '3'.code.toByte(),
            4, 0, 0,
            syncSafeByte(payload.size, 21),
            syncSafeByte(payload.size, 14),
            syncSafeByte(payload.size, 7),
            syncSafeByte(payload.size, 0),
        )
        return header + payload
    }

    private fun userTextFrame(description: String, value: String): ByteArray {
        val content = byteArrayOf(3) +
            description.toByteArray(Charsets.UTF_8) +
            byteArrayOf(0) +
            value.toByteArray(Charsets.UTF_8)
        return frame("TXXX", content)
    }

    private fun textFrame(id: String, value: String): ByteArray =
        frame(id, byteArrayOf(3) + value.toByteArray(Charsets.UTF_8))

    private fun frame(id: String, content: ByteArray): ByteArray {
        require(id.length == 4)
        val size = content.size
        require(size <= 0x0fffffff) { "ID3 frame exceeds the v2.4 sync-safe size limit." }
        val frameHeader = byteArrayOf(
            id[0].code.toByte(), id[1].code.toByte(), id[2].code.toByte(), id[3].code.toByte(),
            syncSafeByte(size, 21), syncSafeByte(size, 14),
            syncSafeByte(size, 7), syncSafeByte(size, 0),
            0, 0,
        )
        return frameHeader + content
    }

    private fun syncSafeByte(value: Int, shift: Int): Byte =
        ((value ushr shift) and 0x7f).toByte()

    private const val MAX_TAG_BYTES = 1024 * 1024
}
