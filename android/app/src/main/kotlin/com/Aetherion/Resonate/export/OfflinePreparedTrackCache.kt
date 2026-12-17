package com.Aetherion.Resonate.export

import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest

/** Validates and reuses fully prepared per-track PCM spools across WorkManager retries. */
internal object OfflinePreparedTrackCache {
    fun fingerprint(
        track: OfflineMixRenderPlan.Track,
        sampleRate: Int,
        sourceRevision: String,
    ): String {
        require(sourceRevision.isNotBlank()) { "Source revision must be stable and non-empty." }
        val canonical = listOf(track.songId, track.sourceUri, track.durationFrames, track.sourceStartFrame, track.sourceEndFrame, sampleRate, sourceRevision).joinToString("\u0000")
        val digest = MessageDigest.getInstance("SHA-256").digest(canonical.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    fun load(spoolFile: File, expectedFingerprint: String, sampleRate: Int, expectedFrames: Long): OfflinePreparedTrack? {
        val metadataFile = metadataFile(spoolFile)
        if (!spoolFile.isFile || !metadataFile.isFile) { discard(spoolFile); return null }
        return try {
            val json = JSONObject(metadataFile.readText(Charsets.UTF_8))
            require(json.optInt("schemaVersion") == 1)
            require(json.getString("fingerprint") == expectedFingerprint)
            require(json.getInt("sampleRate") == sampleRate)
            val frames = json.getLong("frameCount")
            require(frames == expectedFrames && frames > 0L)
            require(spoolFile.length() == Math.multiplyExact(frames, BYTES_PER_STEREO_FRAME))
            require(json.getString("sha256") == sha256(spoolFile))
            OfflinePreparedTrack(spoolFile, frames, sampleRate)
        } catch (_: Exception) { discard(spoolFile); null }
    }

    fun save(spool: OfflinePreparedTrack, fingerprint: String) {
        require(spool.sampleRate in 8_000..96_000 && spool.frameCount > 0L)
        require(spool.file.isFile && spool.file.length() == Math.multiplyExact(spool.frameCount, BYTES_PER_STEREO_FRAME))
        val destination = metadataFile(spool.file)
        val temporary = File.createTempFile(".${destination.name}-", ".pending", destination.parentFile)
        try {
            val json = JSONObject().put("schemaVersion", 1).put("fingerprint", fingerprint).put("sampleRate", spool.sampleRate).put("frameCount", spool.frameCount).put("sha256", sha256(spool.file))
            FileOutputStream(temporary).use { output -> output.write(json.toString().toByteArray(Charsets.UTF_8)); output.flush(); output.fd.sync() }
            if (!temporary.renameTo(destination)) throw IllegalStateException("Could not commit prepared PCM cache metadata.")
        } catch (error: Throwable) { temporary.delete(); throw error }
    }

    fun discard(spoolFile: File) { spoolFile.delete(); metadataFile(spoolFile).delete() }
    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (count > 0) digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun metadataFile(spoolFile: File) = File(spoolFile.parentFile, "${spoolFile.name}.json")
    private const val BYTES_PER_STEREO_FRAME = 4L
}
