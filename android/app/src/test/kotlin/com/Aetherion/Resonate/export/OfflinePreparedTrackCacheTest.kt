package com.Aetherion.Resonate.export

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflinePreparedTrackCacheTest {
    private fun track() = OfflineMixRenderPlan.Track("song-a", "content://media/external/audio/media/7", 10_000L, 0L, 0L, 9_000L)

    @Test fun reusesOnlyMatchingCompletePreparedSpool() {
        val directory = createTempDir(prefix = "resonate-pcm-cache-")
        try {
            val file = File(directory, "track-000.pcm"); file.writeBytes(ByteArray(9_000 * 4))
            val fingerprint = OfflinePreparedTrackCache.fingerprint(track(), 48_000, "source-revision-a")
            OfflinePreparedTrackCache.save(OfflinePreparedTrack(file, 9_000L, 48_000), fingerprint)
            val cached = OfflinePreparedTrackCache.load(file, fingerprint, 48_000, 9_000L)
            assertEquals(9_000L, cached?.frameCount); assertEquals(48_000, cached?.sampleRate)
        } finally { directory.deleteRecursively() }
    }

    @Test fun changedSourceRevisionInvalidatesPreparedSpool() {
        val directory = createTempDir(prefix = "resonate-pcm-source-revision-")
        try {
            val file = File(directory, "track-000.pcm")
            file.writeBytes(ByteArray(9_000 * 4))
            val original = OfflinePreparedTrackCache.fingerprint(track(), 48_000, "source-revision-a")
            OfflinePreparedTrackCache.save(OfflinePreparedTrack(file, 9_000L, 48_000), original)

            val changed = OfflinePreparedTrackCache.fingerprint(track(), 48_000, "source-revision-b")
            assertNull(OfflinePreparedTrackCache.load(file, changed, 48_000, 9_000L))
            assertTrue(!file.exists())
        } finally { directory.deleteRecursively() }
    }

    @Test fun discardsCacheWhenFingerprintDoesNotMatch() {
        val directory = createTempDir(prefix = "resonate-pcm-cache-invalid-")
        try {
            val file = File(directory, "track-000.pcm"); file.writeBytes(ByteArray(9_000 * 4))
            val fingerprint = OfflinePreparedTrackCache.fingerprint(track(), 48_000, "source-revision-a")
            OfflinePreparedTrackCache.save(OfflinePreparedTrack(file, 9_000L, 48_000), fingerprint)
            assertNull(OfflinePreparedTrackCache.load(file, "different-fingerprint", 48_000, 9_000L))
            assertTrue(!file.exists())
        } finally { directory.deleteRecursively() }
    }

    @Test fun discardsOversizedLegacySpoolInsteadOfReusingIt() {
        val directory = createTempDir(prefix = "resonate-pcm-cache-oversized-")
        try {
            val file = File(directory, "track-000.pcm")
            file.writeBytes(ByteArray(9_001 * 4))
            val fingerprint = OfflinePreparedTrackCache.fingerprint(track(), 48_000, "source-revision-a")
            OfflinePreparedTrackCache.save(OfflinePreparedTrack(file, 9_001L, 48_000), fingerprint)
            assertNull(OfflinePreparedTrackCache.load(file, fingerprint, 48_000, 9_000L))
            assertTrue(!file.exists())
        } finally { directory.deleteRecursively() }
    }

    @Test fun discardsCacheWhenSpoolContentChangesWithoutLengthChange() {
        val directory = createTempDir(prefix = "resonate-pcm-cache-corrupt-")
        try {
            val file = File(directory, "track-000.pcm")
            file.writeBytes(ByteArray(9_000 * 4))
            val fingerprint = OfflinePreparedTrackCache.fingerprint(track(), 48_000, "source-revision-a")
            OfflinePreparedTrackCache.save(OfflinePreparedTrack(file, 9_000L, 48_000), fingerprint)
            file.writeBytes(ByteArray(9_000 * 4) { if (it == 100) 1 else 0 })

            assertNull(OfflinePreparedTrackCache.load(file, fingerprint, 48_000, 9_000L))
            assertTrue(!file.exists())
        } finally { directory.deleteRecursively() }
    }

    @Test fun discardsCacheWhenSpoolLengthDoesNotMatchMetadata() {
        val directory = createTempDir(prefix = "resonate-pcm-cache-short-")
        try {
            val file = File(directory, "track-000.pcm"); file.writeBytes(ByteArray(16))
            val fingerprint = OfflinePreparedTrackCache.fingerprint(track(), 48_000, "source-revision-a")
            OfflinePreparedTrackCache.save(OfflinePreparedTrack(file, 4L, 48_000), fingerprint)
            file.appendBytes(byteArrayOf(1))
            assertNull(OfflinePreparedTrackCache.load(file, fingerprint, 48_000, 4L))
            assertTrue(!file.exists())
        } finally { directory.deleteRecursively() }
    }
}