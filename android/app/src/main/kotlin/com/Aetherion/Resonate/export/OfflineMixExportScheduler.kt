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
    fun enqueue(
        context: Context,
        planJson: String,
        metadata: OfflineId3Tag.Metadata,
        bitrateKbps: Int,
        displayName: String,
    ): String {
        val appContext = context.applicationContext
        val existingJobId = OfflineMixExportJobStore.findActiveJobForDisplayName(appContext, displayName)
        require(existingJobId == null) {
            "An export named \"$displayName\" is already queued or running (job ${existingJobId?.take(8)})."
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
        val request = OneTimeWorkRequestBuilder<OfflineMixExportWorker>()
            .setInputData(Data.Builder().putString(OfflineMixExportWorker.KEY_JOB_ID, id).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .build()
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

    internal fun workName(jobId: String): String = "resonate_mix_export_$jobId"
}
