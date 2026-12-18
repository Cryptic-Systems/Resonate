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
                    // SAF remains authoritative for provider-backed or unmappable IDs.
                }
            }
            return result
        }
    
        private fun isInSelectedFolder(
            relativePath: String?,
            volumeName: String?,
            prefixesByVolume: Map<String, Set<String>>,
        ): Boolean = SelectedFolderPathPolicy.matches(relativePath, volumeName, prefixesByVolume)

    
        private fun querySelectedAudio(folders: List<String>, minimumDurationMs: Int = 0, includeSize: Boolean = false, includeNonMusic: Boolean = false, afterId: Long = 0L, pageSize: Int = 0): Any {
            if (!hasAudioPermission()) throw SecurityException("Audio library permission is required to scan MediaStore.")
            val prefixesByVolume = selectedPrefixes(folders)
            // RELATIVE_PATH was added in Android 10 (API 29). Including it in
            // the projection on Android 7/8 makes MediaStore queries fail before
            // any tracks are returned, even though mode-folder playback can work.
            // Keep the older DATA column as the compatibility fallback.
            val projectionColumns = mutableListOf(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.TITLE,
                MediaStore.Audio.Media.ARTIST,
                MediaStore.Audio.Media.ALBUM,
                MediaStore.Audio.Media.DURATION,
                MediaStore.Audio.Media.DATE_ADDED,
                MediaStore.Audio.Media.SIZE,
                MediaStore.Audio.Media.DATA,
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                projectionColumns.add(MediaStore.Audio.Media.RELATIVE_PATH)
                projectionColumns.add(MediaStore.MediaColumns.VOLUME_NAME)
            }
            val projection = projectionColumns.toTypedArray()
            // includeNonMusic is a classification override, not a folder-only option.
            // Apply it consistently to whole-library and selected-folder scans.
            val selection = StringBuilder(if (includeNonMusic) "1=1" else "${MediaStore.Audio.Media.IS_MUSIC} != 0")
            val selectionArgs = mutableListOf<String>()
            if (minimumDurationMs > 0) {
                selection.append(" AND ${MediaStore.Audio.Media.DURATION} >= ?")
                selectionArgs.add(minimumDurationMs.toString())
            }
            if (pageSize > 0) {
                selection.append(" AND ${MediaStore.Audio.Media._ID} > ?")
                selectionArgs.add(afterId.toString())
            }
            val songs = mutableListOf<Map<String, Any?>>()
            var totalSize = 0L
            var nextAfterId = afterId
            var hasMore = false
            val cursor = activity.contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection,
                selection.toString(),
                if (selectionArgs.isEmpty()) null else selectionArgs.toTypedArray(),
                if (pageSize > 0) "${MediaStore.Audio.Media._ID} ASC" else "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC",
            ) ?: throw IllegalStateException("MediaStore returned no cursor. The library scan did not complete.")
            cursor.use {
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
                val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
                val durationCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
                val dateCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_ADDED)
                val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
                val dataCol = cursor.getColumnIndex(MediaStore.Audio.Media.DATA)
                val relativeCol = cursor.getColumnIndex(MediaStore.Audio.Media.RELATIVE_PATH)
                val volumeCol = cursor.getColumnIndex(MediaStore.MediaColumns.VOLUME_NAME)
                while (cursor.moveToNext()) {
                    val relativePath = if (relativeCol >= 0) cursor.getString(relativeCol) else null
                    val volumeName = if (volumeCol >= 0) cursor.getString(volumeCol) else null
                    if (folders.isNotEmpty() && !isInSelectedFolder(relativePath, volumeName, prefixesByVolume)) continue
                    if (pageSize > 0 && songs.size >= pageSize) {
                        hasMore = true
                        break
                    }
                    val size = cursor.getLong(sizeCol)
                    if (includeSize) { totalSize += size; continue }
                    val id = cursor.getLong(idCol)
                    nextAfterId = id
                    val contentUri = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id).toString()
                    songs.add(
                        mapOf(
                            "mediaStoreId" to id,
                            "filePath" to contentUri,
                            "title" to (cursor.getString(titleCol) ?: "Unknown Title"),
                            "artist" to (cursor.getString(artistCol) ?: "Unknown Artist"),
                            "album" to (cursor.getString(albumCol) ?: "Unknown Album"),
                            "duration" to cursor.getLong(durationCol),
                            "dateAdded" to cursor.getLong(dateCol),
                            "size" to size,
                        )
                    )
                }
            }
            return when {
                includeSize -> totalSize
                pageSize > 0 -> mapOf("songs" to songs, "nextAfterId" to nextAfterId, "hasMore" to hasMore)
                else -> songs
            }
        }
    
        /**
         * Scan the selected SAF tree directly. MediaStore can omit audiobook formats
         * (notably .m4b) or files that have not been indexed yet, so Mode folders must
         * not depend on READ_MEDIA_AUDIO or IS_MUSIC classification.
         */
        fun scanModeFolderAsync(folderUri: String, result: MethodChannel.Result) {
            folderScanExecutor.execute {
                try {
                    val songs = scanModeFolder(folderUri)
                    activity.runOnUiThread { result.success(songs) }
                } catch (e: Exception) {
                    android.util.Log.w("ResonateModes", "Mode folder scan failed", e)
                    activity.runOnUiThread {
                        result.error("MODE_FOLDER_SCAN_FAILED", e.message ?: "Unable to scan selected folder", null)
                    }
                }
            }
        }
    
    /**
     * Prefer the canonical MediaStore URI when a SAF-discovered file is already
     * indexed. This makes the SAF fallback idempotent with the paged MediaStore
     * pass instead of inserting a second library row for the same file.
     */
    private fun findIndexedAudioUri(documentId: String, displayName: String): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val relativePath = AudioFormatRecognitionPolicy.relativeParentPath(documentId) ?: return null
        val projection = arrayOf(MediaStore.Audio.Media._ID)
        val selection = "${MediaStore.Audio.Media.RELATIVE_PATH} = ? AND ${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND ${MediaStore.MediaColumns.VOLUME_NAME} = ?"
        return activity.contentResolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            projection,
            selection,
            arrayOf(relativePath, displayName, MediaStore.VOLUME_EXTERNAL_PRIMARY),
            null,
        )?.use { cursor ->
            if (!cursor.moveToFirst()) null
            else ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, cursor.getLong(0))
        }
    }

        private fun scanModeFolder(folderUri: String): List<Map<String, Any?>> {
            if (folderUri.isBlank()) return emptyList()
            val treeUri = Uri.parse(folderUri)
            val hasReadGrant = activity.contentResolver.persistedUriPermissions.any {
                it.uri == treeUri && it.isReadPermission
            }
            if (!hasReadGrant) {
                throw SecurityException(
                    "Saved access to this folder has expired. Remove it and select the folder again."
                )
            }
            val rootDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
            val results = mutableListOf<Map<String, Any?>>()
            val visited = mutableSetOf<String>()
            fun visit(documentId: String, depth: Int) {
                if (depth > 32 || !visited.add(documentId)) return
                val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, documentId)
                val cursor = activity.contentResolver.query(
                    childrenUri,
                    arrayOf(
                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                        DocumentsContract.Document.COLUMN_MIME_TYPE,
                    ),
                    null,
                    null,
                    null,
                ) ?: throw IllegalStateException(
                    "Storage provider returned no listing for selected folder: $documentId"
                )
                cursor.use {
                    val idColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                    val nameColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                    val mimeColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                    if (idColumn < 0 || nameColumn < 0 || mimeColumn < 0) {
                        throw IllegalStateException("Storage provider returned an unreadable folder listing")
                    }
                    while (cursor.moveToNext()) {
                        val childId = cursor.getString(idColumn) ?: continue
                        val name = cursor.getString(nameColumn) ?: "Unknown Title"
                        val mime = cursor.getString(mimeColumn) ?: ""
                        if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                            visit(childId, depth + 1)
                            continue
                        }
                        if (!AudioFormatRecognitionPolicy.isRecognized(name, mime)) continue
                        val fileUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                        val libraryUri = findIndexedAudioUri(childId, name) ?: fileUri
                        var title = name.substringBeforeLast('.', name).ifBlank { "Unknown Title" }
                        var artist = "Unknown Artist"
                        var album = "Unknown Album"
                        var durationMs = 0L
                        val metadata = MediaMetadataRetriever()
                        try {
                            metadata.setDataSource(activity, fileUri)
                            title = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)
                                ?.takeIf { it.isNotBlank() } ?: title
                            artist = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)
                                ?.takeIf { it.isNotBlank() } ?: artist
                            album = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM)
                                ?.takeIf { it.isNotBlank() } ?: album
                            durationMs = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                                ?.toLongOrNull() ?: 0L
                        } catch (e: Exception) {
                            android.util.Log.d("ResonateModes", "Metadata unavailable for $name", e)
                        } finally {
                            try { metadata.release() } catch (_: Exception) {}
                        }
                        results.add(
                            mapOf(
                                "filePath" to libraryUri.toString(),
                                "title" to title,
                                "artist" to artist,
                                "album" to album,
                                "duration" to durationMs,
                                "dateAdded" to 0L,
                            )
                        )
                    }
                }
            }
            visit(rootDocumentId, 0)
            return results
        }
    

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
