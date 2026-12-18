package com.Aetherion.Resonate

import android.app.Activity
import android.content.ContentUris
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Owns MediaStore queries and recursive Storage Access Framework scans.
 * Folder picking and persisted permission grants remain in MainActivity because
 * they depend on activity-result lifecycle callbacks.
 */
internal class FolderScanHandler(
    private val activity: Activity,
    private val hasAudioPermission: () -> Boolean,
) {
    private val folderScanExecutor = Executors.newSingleThreadExecutor()

        private fun selectedPrefixes(folders: List<String>): Map<String, Set<String>> {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return emptyMap()
            val availableVolumes = MediaStore.getExternalVolumeNames(activity)
            val result = mutableMapOf<String, MutableSet<String>>()
            folders.forEach { value ->
                try {
                    val documentId = DocumentsContract.getTreeDocumentId(Uri.parse(value))
                    val separator = documentId.indexOf(':')
                    if (separator < 0) return@forEach
                    val volumeId = documentId.substring(0, separator)
                    val volumeName = if (volumeId.equals("primary", ignoreCase = true)) {
                        MediaStore.VOLUME_EXTERNAL_PRIMARY
                    } else {
                        availableVolumes.firstOrNull { it.equals(volumeId, ignoreCase = true) }
                            ?: return@forEach
                    }
                    val path = documentId.substring(separator + 1).trim('/')
                    val prefix = if (path.isEmpty()) "" else "$path/"
                    result.getOrPut(volumeName) { mutableSetOf() }.add(prefix)
                } catch (_: Exception) {
                    // SAF remains the authoritative fallback for provider-backed
                    // or otherwise unmappable document IDs.
                }
            }
            return result
        }

        private fun isInSelectedFolder(
            relativePath: String?,
            volumeName: String?,
            prefixesByVolume: Map<String, Set<String>>,
        ): Boolean = SelectedFolderPathPolicy.matches(relativePath, volumeName, prefixesByVolume)

    fun scanAudioPageAsync(
        folders: List<String>,
        minimumDurationMs: Int,
        afterId: Long,
        pageSize: Int,
        includeNonMusic: Boolean,
        result: MethodChannel.Result,
    ) {
        folderScanExecutor.execute {
            try {
                @Suppress("UNCHECKED_CAST")
                val page = querySelectedAudio(
                    folders,
                    minimumDurationMs,
                    includeSize = false,
                    includeNonMusic = includeNonMusic,
                    afterId = afterId,
                    pageSize = pageSize.coerceIn(1, 500),
                ) as Map<String, Any?>
                activity.runOnUiThread { result.success(page) }
            } catch (error: Throwable) {
                android.util.Log.w("ResonateLibrary", "Paged MediaStore scan failed", error)
                activity.runOnUiThread {
                    result.error("MEDIA_STORE_SCAN_FAILED", error.message ?: "Unable to scan audio library", null)
                }
            }
        }
    }

        fun scanAudio(folders: List<String>, minimumDurationMs: Int, includeNonMusic: Boolean = false): List<Map<String, Any?>> =
            @Suppress("UNCHECKED_CAST")
            (querySelectedAudio(folders, minimumDurationMs, includeSize = false, includeNonMusic = includeNonMusic) as List<Map<String, Any?>>)
    
        fun getAudioSize(folders: List<String>): Long =
            querySelectedAudio(folders, includeSize = true) as Long

    fun release(preservePendingResults: Boolean = false) {
        // Do not discard queued scans while the retained FlutterEngine still
        // owns their pending MethodChannel.Result callbacks.
        if (preservePendingResults) {
            folderScanExecutor.shutdown()
        } else {
            folderScanExecutor.shutdownNow()
        }
    }
}
