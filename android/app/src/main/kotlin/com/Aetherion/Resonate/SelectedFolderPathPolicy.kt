package com.Aetherion.Resonate

/**
 * Matches MediaStore RELATIVE_PATH values only within the volume represented
 * by the SAF tree document ID. Relative paths are not globally unique across
 * primary and removable storage.
 */
internal object SelectedFolderPathPolicy {
    fun volumeNameForDocumentId(
        documentId: String,
        availableVolumeNames: Set<String>,
        primaryVolumeName: String,
    ): String? {
        val separator = documentId.indexOf(':')
        if (separator <= 0) return null
        val volumeId = documentId.substring(0, separator)
        return if (volumeId.equals("primary", ignoreCase = true)) primaryVolumeName
        else availableVolumeNames.firstOrNull { it.equals(volumeId, ignoreCase = true) }
    }

    fun matches(
        relativePath: String?,
        volumeName: String?,
        selectedPrefixesByVolume: Map<String, Set<String>>,
    ): Boolean {
        if (volumeName.isNullOrBlank()) return false
        val prefixes = selectedPrefixesByVolume[volumeName] ?: return false
        if (prefixes.isEmpty()) return false
        if (prefixes.any { normalizePrefix(it).isEmpty() }) return true
        val relative = normalizeRelativePath(relativePath ?: return false)
        if (relative.isEmpty()) return false
        return prefixes.any { relative.startsWith(normalizePrefix(it)) }
    }

    private fun normalizePrefix(value: String): String {
        val normalized = value.replace('\\', '/').trim('/')
        return if (normalized.isEmpty()) "" else "$normalized/"
    }

    private fun normalizeRelativePath(value: String): String =
        value.replace('\\', '/').trim('/').let { if (it.isEmpty()) "" else "$it/" }
}
