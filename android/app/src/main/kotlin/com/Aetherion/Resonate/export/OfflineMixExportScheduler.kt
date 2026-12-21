package com.Aetherion.Resonate.export

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

/** Creates a durable descriptor first, then enqueues WorkManager with only its stable ID. */
internal object OfflineMixExportScheduler {
    @Synchronized
    fun enqueue(
        context: Context,
        planJson: String,
        metadata: OfflineId3Tag.Metadata,
        bitrateKbps: Int,
        displayName: String,
    ): String {
        val appContext = context.applicationContext
        val workManager = WorkManager.getInstance(appContext)
        val existingJobId = OfflineMixExportJobStore.findActiveJobForDisplayName(appContext, displayName)
        if (existingJobId != null) {
            val existingWork = workManager.getWorkInfosForUniqueWork(workName(existingJobId)).get()
            if (existingWork.any { !it.state.isFinished }) return existingJobId

            // Recover the narrow crash window where the durable descriptor was
            // saved but WorkManager had not accepted the request, or where the
            // worker stopped after a non-terminal state was persisted.
            workManager.enqueueUniqueWork(
                workName(existingJobId),
                ExistingWorkPolicy.KEEP,
                request(existingJobId),
            ).result.get()
            return existingJobId
        }
        val id = OfflineMixExportJobStore.newId()
        OfflineMixExportJobStore.save(
            appContext,
            OfflineMixExportJobStore.Job(
                id = id,
                planJson = planJson,
                metadata = metadata,
                bitrateKbps = bitrateKbps,
                displayName = displayName,
            ),
        )
        val request = request(id)
        try {
            // The method-channel caller waits on this scheduler from a dedicated
            // background executor. Await WorkManager's database operation so the
            // UI is not told "queued" before the request is durably accepted.
            WorkManager.getInstance(appContext).enqueueUniqueWork(
                workName(id),
                ExistingWorkPolicy.KEEP,
                request,
            ).result.get()
        } catch (error: Throwable) {
            OfflineMixExportJobStore.updateState(
                appContext,
                id,
                OfflineMixExportJobStore.State("failed", detail = error.message ?: "Could not enqueue export."),
            )
            // Keep the failure state for the UI, but discard the immutable
            // descriptor because no worker owns this request.
            OfflineMixExportJobStore.deleteDescriptor(appContext, id)
            throw error
        }
        return id
    }

    /** Re-enqueue durable jobs whose WorkManager request was lost before acceptance. */
    fun recoverPendingJobs(context: Context) {
        val appContext = context.applicationContext
        val workManager = WorkManager.getInstance(appContext)
        OfflineMixExportJobStore.recoverableJobIds(appContext).forEach { jobId ->
            runCatching {
                val existing = workManager.getWorkInfosForUniqueWork(workName(jobId)).get()
                if (existing.none { !it.state.isFinished }) {
                    workManager.enqueueUniqueWork(
                        workName(jobId),
                        ExistingWorkPolicy.KEEP,
                        request(jobId),
                    ).result.get()
                }
            }.onFailure { error ->
                android.util.Log.w(
                    "ResonateMixExport",
                    "Could not recover pending export ${jobId.take(8)}: ${error.message}",
                )
            }
        }
    }

    fun cancel(context: Context, jobId: String) {
        val appContext = context.applicationContext
        if (!OfflineMixExportJobStore.requestCancellation(appContext, jobId)) return
        // Wait for WorkManager to persist cancellation. A queued worker may never
        // run, so it cannot be relied upon to turn cancel_requested into cancelled.
        try {
            WorkManager.getInstance(appContext)
                .cancelUniqueWork(workName(jobId))
                .result
                .get()
            OfflineMixExportJobStore.updateState(
                appContext,
                jobId,
                OfflineMixExportJobStore.State("cancelled"),
            )
            // A queued job may never get a worker callback to remove its
            // immutable descriptor. Keep the compact cancelled state for history,
            // but release the potentially large plan descriptor after WorkManager
            // has durably accepted cancellation. A running worker already holds
            // its loaded job in memory and performs its own cache cleanup.
            runCatching { OfflineMixExportJobStore.deleteDescriptor(appContext, jobId) }
        } catch (interrupted: InterruptedException) {
            Thread.currentThread().interrupt()
            throw interrupted
        }
    }

    private fun request(jobId: String) = OneTimeWorkRequestBuilder<OfflineMixExportWorker>()
        .setInputData(Data.Builder().putString(OfflineMixExportWorker.KEY_JOB_ID, jobId).build())
        .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
        .build()

    internal fun workName(jobId: String): String = "resonate_mix_export_$jobId"
}
