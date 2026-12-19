package com.Aetherion.Resonate.export

import android.content.Context
import android.system.Os
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

/** Durable job descriptors live in app-private files; WorkManager Data carries only the UUID. */
internal object OfflineMixExportJobStore {
    data class Job(
        val id: String,
        val planJson: String,
        val metadata: OfflineId3Tag.Metadata,
        val bitrateKbps: Int,
        val displayName: String,
    )

    data class State(
        val status: String,
        val renderedFrames: Long = 0L,
        val totalFrames: Long = 0L,
        val detail: String? = null,
        val outputUri: String? = null,
        val displayName: String? = null,
        val createdAtEpochMs: Long = 0L,
    )

    fun newId(): String = UUID.randomUUID().toString()

    /** Finds a live job targeting the same output name before another is created. */
    @Synchronized
    fun findActiveJobForDisplayName(context: Context, displayName: String): String? {
        if (displayName.isBlank()) return null
        val files = jobDirectory(context).listFiles()
            ?: throw IllegalStateException("Could not inspect existing export jobs.")
        for (file in files) {
            if (!file.isFile || !file.name.endsWith(".json") || file.name.endsWith(".state.json")) continue
            val id = file.name.removeSuffix(".json")
            if (!isValidId(id)) continue
            val descriptor = runCatching { JSONObject(file.readText(Charsets.UTF_8)) }.getOrNull() ?: continue
            if (descriptor.optString("displayName") != displayName) continue
            val state = runCatching { readState(context, id) }.getOrNull()
            // A missing/corrupt state record beside a valid descriptor is not
            // proof that the job is finished; let the scheduler recover it.
            if (state == null || isActiveJobState(state.status)) return id
        }
        return null
    }

    internal fun isActiveJobState(status: String?): Boolean =
        status in setOf("queued", "running", "paused", "publishing", "cancel_requested")

    /** Durable descriptors left without live WorkManager work are safe to reschedule. */
    @Synchronized
    fun recoverableJobIds(context: Context): List<String> {
        val files = jobDirectory(context).listFiles()
            ?: throw IllegalStateException("Could not inspect pending export jobs.")
        return files.mapNotNull { file ->
            if (!file.isFile || !file.name.endsWith(".json") || file.name.endsWith(".state.json")) {
                return@mapNotNull null
            }
            val id = file.name.removeSuffix(".json")
            if (!isValidId(id)) return@mapNotNull null
            val state = runCatching { readState(context, id) }.getOrNull()
            if (state == null || isActiveJobState(state.status)) id else null
        }
    }

    fun save(context: Context, job: Job) {
        require(isValidId(job.id)) { "Invalid export job ID." }
        OfflineMixRenderPlan.fromJson(job.planJson)
        require(job.bitrateKbps in setOf(128, 192, 256, 320)) { "Unsupported MP3 bitrate." }
        OfflineMixDisplayName.requireValid(job.displayName)
        OfflineId3Tag.encode(job.metadata)

        val json = JSONObject()
            .put("schemaVersion", 1)
            .put("id", job.id)
            .put("planJson", job.planJson)
            .put("bitrateKbps", job.bitrateKbps)
            .put("displayName", job.displayName)
            .put("metadata", JSONObject()
                .put("title", job.metadata.title)
                .put("artists", JSONArray(job.metadata.artists))
                .put("album", job.metadata.album)
                .put("trackListing", JSONArray(job.metadata.trackListing))
                .put("encoder", job.metadata.encoder))
        val descriptor = descriptorFile(context, job.id)
        val state = stateFile(context, job.id)
        try {
            writeAtomically(descriptor, json.toString())
            writeState(context, job.id, State("queued", displayName = job.displayName, createdAtEpochMs = System.currentTimeMillis()))
        } catch (error: Throwable) {
            // A partially created job must never be mistaken for an enqueued
            // export. Remove both records so a later request cannot inherit it.
            descriptor.delete()
            state.delete()
            throw error
        }
    }

    fun load(context: Context, id: String): Job? {
        if (!isValidId(id)) return null
        val file = descriptorFile(context, id)
        if (!file.isFile) return null
        val json = JSONObject(file.readText(Charsets.UTF_8))
        require(json.optInt("schemaVersion") == 1 && json.optString("id") == id) {
            "Export job descriptor is invalid."
        }
        val metadataJson = json.getJSONObject("metadata")
        val metadata = OfflineId3Tag.Metadata(
            title = metadataJson.getString("title"),
            artists = metadataJson.getJSONArray("artists").toStringList(),
            album = metadataJson.getString("album"),
            trackListing = metadataJson.getJSONArray("trackListing").toStringList(),
            encoder = metadataJson.optString("encoder", "Resonate"),
        )
        val job = Job(
            id = id,
            planJson = json.getString("planJson"),
            metadata = metadata,
            bitrateKbps = json.getInt("bitrateKbps"),
            displayName = json.getString("displayName"),
        )
        OfflineMixRenderPlan.fromJson(job.planJson)
        OfflineId3Tag.encode(metadata)
        return job
    }

    @Synchronized
    fun updateState(context: Context, id: String, state: State) {
        require(isValidId(id)) { "Invalid export job ID." }
        require(state.status in setOf("queued", "running", "paused", "publishing", "cancel_requested", "cancelled", "completed", "failed")) {
            "Invalid export job state."
        }
        val current = readState(context, id)
        if (!shouldApplyStateUpdate(current, state)) return
        writeState(context, id, state)
    }

    fun readState(context: Context, id: String): State? {
        if (!isValidId(id)) return null
        val file = stateFile(context, id)
        if (!file.isFile) return null
        val json = JSONObject(file.readText(Charsets.UTF_8))
        return State(
            status = json.getString("status"),
            renderedFrames = json.optLong("renderedFrames", 0L),
            totalFrames = json.optLong("totalFrames", 0L),
            detail = json.optString("detail").takeIf { it.isNotBlank() },
            outputUri = json.optString("outputUri").takeIf { it.isNotBlank() },
            displayName = json.optString("displayName").takeIf { it.isNotBlank() },
            createdAtEpochMs = json.optLong("createdAtEpochMs", 0L),
        )
    }

    data class Entry(val id: String, val state: State)

    @Synchronized
    fun listEntries(context: Context): List<Entry> {
        val files = jobDirectory(context).listFiles()
            ?: throw IllegalStateException("Could not inspect export history.")
        return files.mapNotNull { file ->
            if (!file.isFile || !file.name.endsWith(".state.json")) return@mapNotNull null
            val id = file.name.removeSuffix(".state.json")
            if (!isValidId(id)) return@mapNotNull null
            runCatching { readState(context, id) }.getOrNull()?.let { Entry(id, it) }
        }.sortedByDescending { it.state.createdAtEpochMs }
    }

    fun deleteDescriptor(context: Context, id: String) {
        if (isValidId(id)) descriptorFile(context, id).delete()
    }

    fun isCancelRequested(context: Context, id: String): Boolean =
        isCancellationInProgress(readState(context, id))

    internal fun isCancellationInProgress(state: State?): Boolean =
        state?.status in setOf("cancel_requested", "cancelled")

    internal fun completedOutput(state: State?): String? =
        state?.takeIf { it.status == "completed" }?.outputUri?.takeIf { it.isNotBlank() }

    internal fun canRequestCancellation(state: State?): Boolean =
        state != null && state.status != "publishing" &&
            state.status != "cancel_requested" && !isTerminal(state)

    @Synchronized
    fun requestCancellation(context: Context, id: String): Boolean {
        require(isValidId(id)) { "Invalid export job ID." }
        val current = readState(context, id) ?: return false
        if (!canRequestCancellation(current)) return false
        writeState(context, id, current.copy(status = "cancel_requested"))
        return true
    }

    /**
     * Atomically arbitrates a worker failure against cancellation/publication.
     * A separate read-then-update in the worker would leave a race where a
     * cancellation request lands between the check and the failed-state write.
     */
    @Synchronized
    fun finalizeFailure(context: Context, id: String, detail: String): State {
        require(isValidId(id)) { "Invalid export job ID." }
        val current = readState(context, id)
        val next = failureFinalState(current, detail)
        if (next != current) writeState(context, id, next)
        return next
    }

    internal fun failureFinalState(current: State?, detail: String): State = when {
        completedOutput(current) != null -> current!!
        isCancellationInProgress(current) -> State("cancelled")
        else -> State("failed", detail = detail.take(240))
    }

    @Synchronized
    fun beginPublication(context: Context, id: String): Boolean {
        require(isValidId(id)) { "Invalid export job ID." }
        val current = readState(context, id) ?: return false
        if (current.status == "cancel_requested" || isTerminal(current)) return false
        if (current.status != "publishing") {
            writeState(context, id, current.copy(status = "publishing"))
        }
        return true
    }

    internal fun shouldApplyStateUpdate(current: State?, next: State): Boolean {
        if (current == null) return true
        if (current.status == "cancel_requested" && next.status != "cancelled") {
            return false
        }
        if (current.status == "publishing" &&
            next.status !in setOf("publishing", "completed", "failed")) {
            return false
        }
        if (isTerminal(current) && current.status != next.status) return false
        return true
    }

    /** Retry short-lived filesystem/provider I/O failures without discarding prepared PCM. */
    internal fun shouldRetryTransientIoFailure(runAttemptCount: Int): Boolean =
        runAttemptCount in 0 until MAX_TRANSIENT_IO_RETRIES

    private const val MAX_TRANSIENT_IO_RETRIES = 3

    internal fun isTerminal(state: State?): Boolean =
        state != null && state.status in setOf("completed", "failed", "cancelled")

    private fun descriptorFile(context: Context, id: String): File =
        File(jobDirectory(context), "$id.json")

    private fun stateFile(context: Context, id: String): File =
        File(jobDirectory(context), "$id.state.json")

    private fun jobDirectory(context: Context): File =
        File(context.filesDir, "mix_export_jobs").apply {
            require(isDirectory || mkdirs()) { "Could not create export job storage." }
        }

    internal fun withHistoryMetadata(
        state: State,
        previous: State?,
        descriptorName: String?,
        nowEpochMs: Long,
    ): State = state.copy(
        displayName = state.displayName ?: previous?.displayName ?: descriptorName,
        createdAtEpochMs = state.createdAtEpochMs.takeIf { it > 0L }
            ?: previous?.createdAtEpochMs?.takeIf { it > 0L }
            ?: nowEpochMs,
    )

    private fun writeState(context: Context, id: String, state: State) {
        val previous = runCatching { readState(context, id) }.getOrNull()
        val descriptorName = runCatching {
            JSONObject(descriptorFile(context, id).readText(Charsets.UTF_8))
                .optString("displayName").takeIf { it.isNotBlank() }
        }.getOrNull()
        val durable = withHistoryMetadata(
            state = state,
            previous = previous,
            descriptorName = descriptorName,
            nowEpochMs = System.currentTimeMillis(),
        )
        writeAtomically(stateFile(context, id), JSONObject()
            .put("status", durable.status)
            .put("renderedFrames", durable.renderedFrames)
            .put("totalFrames", durable.totalFrames)
            .put("detail", durable.detail)
            .put("outputUri", durable.outputUri)
            .put("displayName", durable.displayName)
            .put("createdAtEpochMs", durable.createdAtEpochMs)
            .toString())
    }

    private fun writeAtomically(destination: File, content: String) {
        val temporary = File.createTempFile(".${destination.nameWithoutExtension}-", ".pending", destination.parentFile)
        try {
            FileOutputStream(temporary).use { output ->
                output.write(content.toByteArray(Charsets.UTF_8))
                output.flush()
                output.fd.sync()
            }
            Os.rename(temporary.absolutePath, destination.absolutePath)
        } catch (error: Throwable) {
            temporary.delete()
            throw error
        }
    }

    private fun JSONArray.toStringList(): List<String> =
        (0 until length()).map { getString(it) }

    internal fun isValidId(id: String): Boolean =
        id.matches(Regex("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}"))
}
