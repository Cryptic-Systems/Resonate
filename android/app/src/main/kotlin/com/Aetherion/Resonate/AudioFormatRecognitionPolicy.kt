package com.Aetherion.Resonate

/** Conservative file-name/MIME recognition for SAF folder discovery. */
internal object AudioFormatRecognitionPolicy {
    val extensions: Set<String> = setOf(
        // Common lossy and lossless formats.
        "aac", "aif", "aiff", "aifc", "alac", "amr", "ape", "flac",
        "m4a", "m4b", "m4p", "mp3", "oga", "ogg", "opus", "wav", "wma", "3ga",
        // Less common audio containers/codecs encountered in personal libraries.
        "ac3", "eac3", "dff", "dsf", "dts", "caf", "mpc", "tta", "wv",
        "au", "snd", "spx", "ra", "voc", "w64", "mka",
        // MIDI is sequenced music rather than decoded PCM audio, but remains discoverable.
        "mid", "midi",
    )

    /**
     * Maps a primary shared-storage SAF document ID to its MediaStore
     * RELATIVE_PATH value. Other volumes/providers are deliberately ignored:
     * their document IDs are not guaranteed to share MediaStore path semantics.
     *
     * Examples:
     *   primary:Music/track.flac -> Music/
     *   primary:Music/Jazz/track.flac -> Music/Jazz/
     */
    fun relativeParentPath(documentId: String): String? {
        val separator = documentId.indexOf(':')
        if (separator <= 0 || documentId.substring(0, separator) != "primary") return null
        val relativeFilePath = documentId.substring(separator + 1).trim('/')
        if (relativeFilePath.isEmpty()) return null
        val parent = relativeFilePath.substringBeforeLast('/', missingDelimiterValue = "")
        if (parent.isEmpty()) return null
        return "$parent/"
    }

    fun isRecognized(displayName: String, mimeType: String?): Boolean {
        if (mimeType.orEmpty().trim().lowercase().startsWith("audio/")) return true
        val extension = displayName.substringAfterLast('.', "").lowercase()
        return extension.isNotEmpty() && extension in extensions
    }
}
