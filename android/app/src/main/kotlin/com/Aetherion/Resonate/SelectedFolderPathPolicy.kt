package com.Aetherion.Resonate

/**
 * Matches MediaStore RELATIVE_PATH values against SAF-selected folder paths.
 *
 * DATA is deliberately not used as a fallback: it is an absolute filesystem path
 * whose volume root cannot be safely inferred from a SAF document ID across
 * primary, removable, and provider-backed storage volumes. On API levels without
 * RELATIVE_PATH, the selected SAF tree scan remains the authoritative discovery
 * path.
 */
internal object SelectedFolderPathPolicy {
    fun matches(relativePath: String?, selectedPrefixes: Set<String>): Boolean {
        if (selectedPrefixes.isEmpty()) return false
        val prefixes = selectedPrefixes.map(::normalizePrefix)
        if (prefixes.any { it.isEmpty() }) return true
        val relative = normalizeRelativePath(relativePath ?: return false)
        if (relative.isEmpty()) return false
        return prefixes.any { relative.startsWith(it) }
    }

    private fun normalizePrefix(value: String): String {
        val normalized = value.replace('\\\\', '/').trim('/')
        return if (normalized.isEmpty()) "" else "$normalized/"
    }

    private fun normalizeRelativePath(value: String): String =
        value.replace('\\\\', '/').trim('/') .let { if (it.isEmpty()) "" else "$it/" }
}
