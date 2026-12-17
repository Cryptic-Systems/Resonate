package com.Aetherion.Resonate.export

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.security.MessageDigest
import java.io.RandomAccessFile
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** Publishes a validated MP3 as a pending MediaStore item, then makes it visible. */
internal object OfflineMixMediaStorePublisher {
    data class Metadata(
        val title: String,
        val artists: List<String>,
        val album: String,
    )

    // A process lock prevents OverlappingFileLockException for concurrent
    // WorkManager threads; the OS file lock also serializes publication if
    // Android ever runs export workers in another app process.
    private val processPublicationLock = ReentrantLock()

    fun publish(
        context: Context,
        stagedFile: File,
        displayName: String,
        metadata: Metadata,
    ): Uri = processPublicationLock.withLock {
        val appContext = context.applicationContext
        val lockFile = File(appContext.filesDir, "mix_export_media_store.publish.lock")
        RandomAccessFile(lockFile, "rw").use { lock ->
            lock.channel.lock().use {
                publishLocked(appContext, stagedFile, displayName, metadata)
            }
        }
    }

    private fun publishLocked(
        context: Context,
        stagedFile: File,
        displayName: String,
        metadata: Metadata,
    ): Uri {
        require(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            "Public MP3 export requires Android 10 or later."
        }
        OfflineMixDisplayName.requireValid(displayName)
        require(metadata.title.isNotBlank() && metadata.album.isNotBlank() &&
            metadata.artists.isNotEmpty()) { "MP3 metadata is incomplete." }
        require(stagedFile.isFile && stagedFile.length() > 0L) { "Staged MP3 file is missing." }

        val resolver = context.contentResolver
        val collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val relativePath = "${Environment.DIRECTORY_MUSIC}/Resonate/"
        val existing = findByName(resolver, collection, displayName, relativePath)
        val matchingCompleted = existing.firstOrNull { (uri, pending) ->
            !pending && sameContent(resolver, uri, stagedFile)
        }
        if (matchingCompleted != null) {
            // A retry after publication is idempotent. Remove only stale duplicates
            // after finding the already-complete matching item.
            existing.filter { it.first != matchingCompleted.first }.forEach { (uri, _) ->
                // Duplicate cleanup is housekeeping; it must never turn an
                // already-verified completed export into a failed job.
                runCatching { resolver.delete(uri, null, null) }
            }
            return matchingCompleted.first
        }
        val previousCompleted = existing.filter { !it.second }.map { it.first }
        // Pending rows are remnants of interrupted attempts and are never user-visible.
        existing.filter { it.second }.forEach { (uri, _) ->
            require(resolver.delete(uri, null, null) == 1) {
                "Could not clean up an earlier incomplete MP3 export."
            }
        }

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, "audio/mpeg")
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
            put(MediaStore.Audio.Media.TITLE, metadata.title)
            put(MediaStore.Audio.Media.ARTIST, metadata.artists.joinToString("; "))
            put(MediaStore.Audio.Media.ALBUM, metadata.album)
        }
        val uri = resolver.insert(collection, values)
            ?: throw IllegalStateException("Android could not create the exported MP3 media item.")
        var isVisible = false
        try {
            val expectedDigest = digest(stagedFile)
            resolver.openOutputStream(uri, "w")?.use { output ->
                stagedFile.inputStream().use { input -> input.copyTo(output, 64 * 1024) }
                output.flush()
            } ?: throw IllegalStateException("Android could not write the exported MP3.")
            val actualDigest = resolver.openInputStream(uri)?.use { digest(it) }
                ?: throw IllegalStateException("Android could not verify the exported MP3.")
            require(MessageDigest.isEqual(expectedDigest, actualDigest)) {
                "Exported MP3 verification failed."
            }
            val published = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            require(resolver.update(uri, published, null, null) == 1) {
                "Android could not publish the completed MP3."
            }
            isVisible = true
            // The old completed export remains intact until this replacement is
            // fully copied, digest-verified and visible in MediaStore. Cleanup
            // after visibility is best-effort and cannot invalidate the new item.
            previousCompleted.forEach { previous ->
                runCatching { resolver.delete(previous, null, null) }
            }
            return uri
        } catch (error: Throwable) {
            // Before visibility, remove the incomplete pending row. After
            // visibility, preserve the verified output even if housekeeping fails.
            if (!isVisible) runCatching { resolver.delete(uri, null, null) }
            throw error
        }
    }

    private fun findByName(
        resolver: android.content.ContentResolver,
        collection: Uri,
        displayName: String,
        relativePath: String,
    ): List<Pair<Uri, Boolean>> {
        val result = mutableListOf<Pair<Uri, Boolean>>()
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.IS_PENDING,
        )
        val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ?"
        val cursor = resolver.query(
            collection,
            projection,
            selection,
            arrayOf(displayName, relativePath),
            null,
        ) ?: throw IllegalStateException("Android could not inspect existing Resonate exports.")
        cursor.use {
            val idColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val pendingColumn = it.getColumnIndexOrThrow(MediaStore.MediaColumns.IS_PENDING)
            while (it.moveToNext()) {
                result += Uri.withAppendedPath(collection, it.getLong(idColumn).toString()) to
                    (it.getInt(pendingColumn) != 0)
            }
        }
        return result
    }

    private fun sameContent(
        resolver: android.content.ContentResolver,
        uri: Uri,
        source: File,
    ): Boolean {
        return try {
            val sourceDigest = digest(source)
            val existingDigest = resolver.openInputStream(uri)?.use { digest(it) } ?: return false
            MessageDigest.isEqual(sourceDigest, existingDigest)
        } catch (_: Exception) {
            false
        }
    }

    private fun digest(file: File): ByteArray =
        file.inputStream().use { digest(it) }

    private fun digest(input: java.io.InputStream): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (count > 0) digest.update(buffer, 0, count)
        }
        return digest.digest()
    }
}
