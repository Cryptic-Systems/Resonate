package com.Aetherion.Resonate

/** Conservative file-name/MIME recognition for SAF folder discovery. */
internal object AudioFormatRecognitionPolicy {
    val extensions: Set<String> = setOf(
        // Common lossy and lossless formats.
        "aac", "aif", "aiff", "aifc", "alac", "amr", "ape", "flac",
        "m4a", "m4b", "m4p", "mp3", "oga", "ogg", "opus", "wav", "wma", "3ga",
        // Less common audio containers/codecs encountered in personal libraries.
        "ac3", "eac3", "dff", "dsf", "dts", "caf", "mpc", "tta", "wv",
        "au", "snd", "spx", "ra", "rm", "voc", "w64", "mka", "3gp", "3g2",
        // MIDI is sequenced music rather than decoded PCM audio, but remains discoverable.
        "mid", "midi",
    )

    fun isRecognized(displayName: String, mimeType: String?): Boolean {
        if (mimeType.orEmpty().trim().lowercase().startsWith("audio/")) return true
        val extension = displayName.substringAfterLast('.', "").lowercase()
        return extension.isNotEmpty() && extension in extensions
    }
}
