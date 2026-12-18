package com.Aetherion.Resonate.export

import android.app.NotificationManager
import android.content.Context
import android.net.Uri
import android.os.StatFs
import androidx.work.CoroutineWorker
import androidx.work.Data
import androidx.work.WorkerParameters
import com.Aetherion.Resonate.TaskNotificationPublisher
import com.Aetherion.Resonate.dsp.OfflineDspSession
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/** Process-death-resilient WorkManager execution for an immutable offline mix export. */
internal class OfflineMixExportWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val jobId = inputData.getString(KEY_JOB_ID)
            ?: return@withContext Result.failure(Data.Builder().putString("error", "Missing export job ID.").build())
        if (!OfflineMixExportJobStore.isValidId(jobId)) {
            return@withContext Result.failure(
                Data.Builder().putString("error", "Invalid export job ID.").build(),
            )
        }
        // Read the durable terminal state before the descriptor. The descriptor
        // is intentionally deleted after successful publication; WorkManager can
        // still redeliver the request if the process dies before it acknowledges
        // Result.success(). A completed state is sufficient to finish idempotently.
        val priorState = try {
            OfflineMixExportJobStore.readState(applicationContext, jobId)
        } catch (error: Exception) {
            return@withContext fail(jobId, error.message ?: "Export job state is invalid.")
        }
        val completedOutput = OfflineMixExportJobStore.completedOutput(priorState)
        if (completedOutput != null) {
            cleanupCompletedArtifacts(jobId)
            TaskNotificationPublisher.post(
                applicationContext,
                jobId,
                "DJ mix exported",
                "Your MP3 mix is available in Music/Resonate.",
                "completed",
                false,
                1000,
                1000,
            )
            return@withContext Result.success(
                Data.Builder().putString("outputUri", completedOutput).build(),
            )
        }
        val job = try {
            OfflineMixExportJobStore.load(applicationContext, jobId)
        } catch (error: Exception) {
            return@withContext fail(jobId, error.message ?: "Export job descriptor is invalid.")
        } ?: return@withContext fail(jobId, "Export job descriptor is missing.")

        if (OfflineMixExportJobStore.isCancelRequested(applicationContext, jobId)) {
            return@withContext cancel(jobId)
        }

        try {
            val plan = OfflineMixRenderPlan.fromJson(job.planJson)
            setForeground(
                TaskNotificationPublisher.foregroundInfo(
                    applicationContext,
                    jobId,
                    "Exporting DJ mix",
                    "Preparing tracks for offline MP3 rendering.",
                ),
            )
            val stagingDirectory = File(applicationContext.cacheDir, "mix_export_staging").apply {
                require(isDirectory || mkdirs()) { "Could not create mix export staging directory." }
            }
            val pcmCache = File(applicationContext.cacheDir, "mix_export_pcm/$jobId")
            // Keep completed per-track spools across WorkManager retries. Each spool
            // is fingerprinted and length-checked before it is reused.
            require(pcmCache.isDirectory || pcmCache.mkdirs()) {
                "Could not create mix PCM cache."
            }
            val stagedMp3 = File(stagingDirectory, "$jobId.mp3")
            // A prior attempt may have died while encoding or after rendering.
            // This attempt always renders from frame zero, so remove only this
            // job's stale output and temporary encoder files before restarting.
            require(clearStagedArtifacts(jobId)) {
                "Could not remove incomplete MP3 staging files from an earlier attempt."
            }
            // Credit only cache files that pass the same fingerprint, exact
            // frame-count, length and digest checks used by the renderer. A
            // process-death partial spool has no valid metadata and earns no credit.
            var reusablePcmBytes = 0L
            for ((index, track) in plan.tracks.withIndex()) {
                val sourceUri = Uri.parse(track.sourceUri)
                val spoolFile = File(pcmCache, "track-${index.toString().padStart(3, '0')}.pcm")
                val revision = runCatching {
                    OfflineSourceRevision.resolve(applicationContext, sourceUri)
                }.getOrNull()
                if (revision == null) {
                    OfflinePreparedTrackCache.discard(spoolFile)
                    continue
                }
                val fingerprint = OfflinePreparedTrackCache.fingerprint(track, plan.sampleRate, revision)
                val cached = OfflinePreparedTrackCache.load(
                    spoolFile,
                    fingerprint,
                    plan.sampleRate,
                    track.sourceEndFrame,
                ) ?: continue
                reusablePcmBytes = Math.addExact(reusablePcmBytes, cached.file.length())
            }
            OfflineMixStorageBudget.requireAvailable(
                plan = plan,
                bitrateKbps = job.bitrateKbps,
                availableBytes = StatFs(applicationContext.cacheDir.absolutePath).availableBytes,
                reusablePcmBytes = reusablePcmBytes,
            )

            OfflineMixExportJobStore.updateState(
                applicationContext,
                jobId,
                OfflineMixExportJobStore.State("running", totalFrames = plan.totalFrames),
            )
            TaskNotificationPublisher.post(
                applicationContext,
                jobId,
                "Exporting DJ mix",
                "Preparing tracks for offline MP3 rendering.",
                "running",
                true,
                0,
                1000,
            )

            val dspSession = OfflineDspSession.create(plan.sampleRate, 2)
                ?: return@withContext fail(jobId, "Could not create the isolated offline DSP engine.")
            val result = try {
                if (!dspSession.configure(plan.dspSettingsJson)) {
                    return@withContext fail(jobId, "The saved DSP settings could not be applied to the offline render engine.")
                }
                var lastProgressPermille = -10
                OfflineMixMp3ExportRunner(applicationContext).export(
                plan = plan,
                cacheDirectory = pcmCache,
                destinationFile = stagedMp3,
                metadata = job.metadata,
                bitrateKbps = job.bitrateKbps,
                nativeApi = OfflineLameJni,
                dspSession = dspSession,
                shouldContinue = {
                    !isStopped && !OfflineMixExportJobStore.isCancelRequested(applicationContext, jobId)
                },
                onProgress = { rendered, total ->
                    val progress = if (total <= 0L) 0 else
                        ((rendered.coerceAtMost(total) * 1000L) / total).toInt()
                    if (progress == 1000 || progress - lastProgressPermille >= 10) {
                        lastProgressPermille = progress
                        OfflineMixExportJobStore.updateState(
                            applicationContext,
                            jobId,
                            OfflineMixExportJobStore.State("running", renderedFrames = rendered, totalFrames = total),
                        )
                        setProgressAsync(
                            Data.Builder()
                                .putLong("renderedFrames", rendered)
                                .putLong("totalFrames", total)
                                .putInt("progressPermille", progress)
                                .build(),
                        )
                        TaskNotificationPublisher.post(
                            applicationContext,
                            jobId,
                            "Exporting DJ mix",
                            "Rendering and encoding ${progress / 10}% complete.",
                            "running",
                            true,
                            progress,
                            1000,
                        )
                    }
                }
                )
            } finally {
                // One DSP handle spans the entire render, including transitions.
                dspSession.close()
            }

            if (result.status == OfflineMixMp3ExportRunner.Result.Status.CANCELLED) {
                if (OfflineMixExportJobStore.isCancelRequested(applicationContext, jobId)) {
                    return@withContext cancel(jobId)
                }
                stagedMp3.delete()
                OfflineMixExportJobStore.updateState(
                    applicationContext,
                    jobId,
                    OfflineMixExportJobStore.State("queued", renderedFrames = 0L, detail = "WorkManager interrupted the export; the next attempt reuses valid prepared tracks and restarts rendering from the beginning."),
                )
                TaskNotificationPublisher.post(
                    applicationContext,
                    jobId,
                    "Mix export paused",
                    "Android interrupted the export. WorkManager will reuse prepared tracks and restart rendering.",
                    "paused",
                    false,
                )
                return@withContext Result.retry()
            }

            if (result.status != OfflineMixMp3ExportRunner.Result.Status.COMPLETED) {
                return@withContext fail(jobId, result.detail ?: "Offline mix rendering failed.")
            }
            if (isStopped) {
                stagedMp3.delete()
                OfflineMixExportJobStore.updateState(
                    applicationContext,
                    jobId,
                    OfflineMixExportJobStore.State("queued", totalFrames = plan.totalFrames, detail = "WorkManager interrupted final publication; it will retry."),
                )
                return@withContext Result.retry()
            }

            // Once publication starts, cancellation is deliberately closed:
            // a pending MediaStore row must be completed or safely retried, not
            // abandoned because a late cancel request raced with publication.
            if (!OfflineMixExportJobStore.beginPublication(applicationContext, jobId)) {
                return@withContext cancel(jobId)
            }
            val publishedUri = OfflineMixMediaStorePublisher.publish(
                context = applicationContext,
                stagedFile = stagedMp3,
                displayName = job.displayName,
                metadata = OfflineMixMediaStorePublisher.Metadata(
                    title = job.metadata.title,
                    artists = job.metadata.artists,
                    album = job.metadata.album,
                ),
            )
            stagedMp3.delete()
            OfflineMixExportJobStore.updateState(
                applicationContext,
                jobId,
                OfflineMixExportJobStore.State(
                    status = "completed",
                    renderedFrames = plan.totalFrames,
                    totalFrames = plan.totalFrames,
                    outputUri = publishedUri.toString(),
                    detail = result.detail,
                ),
            )
            cleanupCompletedArtifacts(jobId)
            TaskNotificationPublisher.post(
                applicationContext,
                jobId,
                "DJ mix exported",
                "Your MP3 mix is available in Music/Resonate.",
                "completed",
                false,
                1000,
                1000,
            )
            Result.success(
                Data.Builder()
                    .putString("outputUri", publishedUri.toString())
                    .putLong("renderedFrames", plan.totalFrames)
                    .build(),
            )
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            clearStagedArtifacts(jobId)
            if (OfflineMixExportJobStore.isCancelRequested(applicationContext, jobId)) {
                return@withContext cancel(jobId)
            }
            // Android/WorkManager interruption is not an export failure. Keep
            // verified prepared PCM so the next attempt can reuse it.
            OfflineMixExportJobStore.updateState(
                applicationContext,
                jobId,
                OfflineMixExportJobStore.State(
                    "queued",
                    detail = "WorkManager interrupted the export; the next attempt will reuse prepared tracks.",
                ),
            )
            TaskNotificationPublisher.post(
                applicationContext,
                jobId,
                "Mix export paused",
                "Android interrupted the export. WorkManager will retry it.",
                "paused",
                false,
            )
            throw cancelled
        } catch (error: java.io.IOException) {
            if (OfflineMixExportJobStore.isCancelRequested(applicationContext, jobId)) {
                cancel(jobId)
            } else if (OfflineMixExportJobStore.shouldRetryTransientIoFailure(runAttemptCount)) {
                // Provider and filesystem I/O can fail transiently (for example,
                // removable media becoming temporarily unavailable). Preserve
                // verified PCM spools and the immutable descriptor for a bounded
                // WorkManager retry instead of turning the first I/O hiccup into
                // a permanent failed export.
                clearStagedArtifacts(jobId)
                val state = OfflineMixExportJobStore.readState(applicationContext, jobId)
                if (state?.status != "publishing") {
                    OfflineMixExportJobStore.updateState(
                        applicationContext,
                        jobId,
                        OfflineMixExportJobStore.State(
                            "queued",
                            totalFrames = state?.totalFrames ?: 0L,
                            detail = "Temporary storage or media I/O failed. Retrying while preserving prepared tracks.",
                        ),
                    )
                }
                TaskNotificationPublisher.post(
                    applicationContext,
                    jobId,
                    "Mix export paused",
                    "Temporary storage or media access failed. Resonate will retry automatically.",
                    "paused",
                    false,
                )
                Result.retry()
            } else {
                fail(jobId, error.message ?: "Offline mix export failed after repeated I/O errors.")
            }
        } catch (error: Exception) {
            fail(jobId, error.message ?: "Offline mix export failed.")
        }
    }

    private fun fail(jobId: String, detail: String): Result {
        // Arbitrate against cancellation and publication under the job-store
        // lock. This must be one atomic transition, not a read followed by a
        // separate update, otherwise cancellation can land between them.
        val finalState = OfflineMixExportJobStore.finalizeFailure(
            applicationContext,
            jobId,
            detail,
        )
        val completedOutput = OfflineMixExportJobStore.completedOutput(finalState)
        if (completedOutput != null) {
            cleanupCompletedArtifacts(jobId)
            return Result.success(
                Data.Builder().putString("outputUri", completedOutput).build(),
            )
        }
        if (finalState.status == "cancelled") {
            return cancel(jobId)
        }

        clearStagedArtifacts(jobId)
        File(applicationContext.cacheDir, "mix_export_pcm/$jobId").deleteRecursively()
        // The terminal state and failure detail are durable; the immutable plan
        // descriptor is no longer needed and can be large for long playlists.
        OfflineMixExportJobStore.deleteDescriptor(applicationContext, jobId)
        TaskNotificationPublisher.post(
            applicationContext,
            jobId,
            "Mix export failed",
            detail.take(240),
            "failed",
            false,
        )
        return Result.failure(Data.Builder().putString("error", detail.take(240)).build())
    }

    private fun cancel(jobId: String): Result {
        clearStagedArtifacts(jobId)
        File(applicationContext.cacheDir, "mix_export_pcm/$jobId").deleteRecursively()
        OfflineMixExportJobStore.updateState(
            applicationContext,
            jobId,
            OfflineMixExportJobStore.State("cancelled"),
        )
        // Preserve the compact terminal state for UI/history, not the full plan.
        OfflineMixExportJobStore.deleteDescriptor(applicationContext, jobId)
        val manager = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(TaskNotificationPublisher.notificationId(jobId))
        return Result.failure(Data.Builder().putString("cancelled", "true").build())
    }


    /**
     * Completed output is already durable in MediaStore and the terminal state
     * is written before this cleanup runs. It is therefore safe to remove all
     * per-job working data during normal completion or idempotent redelivery.
     * Keep the small state record: the UI uses it to display the output URI.
     */
    private fun cleanupCompletedArtifacts(jobId: String) {
        clearStagedArtifacts(jobId)
        File(applicationContext.cacheDir, "mix_export_pcm/$jobId").deleteRecursively()
        OfflineMixExportJobStore.deleteDescriptor(applicationContext, jobId)
    }

    private fun clearStagedArtifacts(jobId: String): Boolean {
        val directory = File(applicationContext.cacheDir, "mix_export_staging")
        var cleared = true
        val output = stagedOutputFile(jobId)
        if (output.exists() && !output.delete()) cleared = false
        directory.listFiles()?.forEach { file ->
            if (file.name.startsWith(".$jobId-") &&
                file.name.endsWith(".pending.mp3") &&
                file.exists() && !file.delete()
            ) {
                cleared = false
            }
        }
        return cleared
    }

    private fun stagedOutputFile(jobId: String): File =
        File(applicationContext.cacheDir, "mix_export_staging/$jobId.mp3")

    companion object {
        const val KEY_JOB_ID = "resonate_mix_export_job_id_v1"
    }
}
