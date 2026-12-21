package com.Aetherion.Resonate.export

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import java.io.File

/**
 * Returns a stable source revision suitable for cache identity, or null when
 * the provider cannot prove that its metadata is versioned. In that case the
 * caller must decode again rather than risk reusing stale PCM.
 */
internal object OfflineSourceRevision {
    /** A source with a stable pre-decode revision must still expose that exact revision afterwards. */
    fun matches(expectedRevision: String, currentRevision: String?): Boolean =
        currentRevision != null && currentRevision == expectedRevision

    fun resolve(context: Context, uri: Uri): String? {
        return when (uri.scheme?.lowercase()) {
            "file" -> {
                val file = uri.path?.let(::File) ?: return null
                if (!file.isFile) return null
                val length = file.length()
                val modified = file.lastModified()
                if (length <= 0L || modified <= 0L) null
                else "file:$length:$modified"
            }
            "content" -> resolveContent(context, uri)
            "android.resource" -> resolveResource(context, uri)
            else -> null
        }
    }

    private fun resolveContent(context: Context, uri: Uri): String? {
        val resolver = context.contentResolver
        val projections = listOf(
            arrayOf(OpenableColumns.SIZE, DocumentsContract.Document.COLUMN_LAST_MODIFIED),
            arrayOf(OpenableColumns.SIZE, MediaStore.MediaColumns.DATE_MODIFIED),
        )
        for (projection in projections) {
            val revision = runCatching {
                resolver.query(uri, projection, null, null, null)?.use { cursor ->
                    if (!cursor.moveToFirst()) return@use null
                    val sizeIndex = cursor.getColumnIndex(projection[0])
                    val modifiedIndex = cursor.getColumnIndex(projection[1])
                    if (sizeIndex < 0 || modifiedIndex < 0 ||
                        cursor.isNull(sizeIndex) || cursor.isNull(modifiedIndex)
                    ) return@use null
                    val size = cursor.getLong(sizeIndex)
                    val modified = cursor.getLong(modifiedIndex)
                    if (size <= 0L || modified <= 0L) null else "content:$size:$modified"
                }
            }.getOrNull()
            if (revision != null) return revision
        }
        // Providers that omit a reliable modification token are deliberately
        // not cacheable. A URI and size alone cannot detect same-size rewrites.
        return null
    }

    private fun resolveResource(context: Context, uri: Uri): String? {
        val packageName = uri.authority?.takeIf { it.isNotBlank() } ?: return null
        return runCatching {
            val info = context.packageManager.getPackageInfo(packageName, 0)
            "resource:${info.lastUpdateTime}:${uri.path}"
        }.getOrNull()
    }
}
