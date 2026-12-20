package com.Aetherion.Resonate.export

/** Shared constraints for MediaStore and filesystem-safe exported MP3 names. */
internal object OfflineMixDisplayName {
    private const val MAX_UTF8_BYTES = 180
    private const val EXTENSION = ".mp3"

    fun requireValid(value: String) {
        require(value.endsWith(EXTENSION, ignoreCase = true)) {
            "Export filename must end in .mp3."
        }
        require(value.none { it == '/' || it.code == 92 || it.code < 0x20 || it.code == 0x7f }) {
            "Export filename contains an invalid path or control character."
        }
        require(value.toByteArray(Charsets.UTF_8).size <= MAX_UTF8_BYTES) {
            "Export filename is too long for reliable media storage."
        }
        val stem = value.dropLast(EXTENSION.length)
        require(stem.isNotBlank() && stem != "." && stem != ".." &&
            !stem.endsWith(' ') && !stem.endsWith('.')) {
            "Export filename must contain a valid mix name."
        }
    }
}
