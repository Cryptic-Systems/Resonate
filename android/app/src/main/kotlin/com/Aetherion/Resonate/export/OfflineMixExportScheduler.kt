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
            WorkManager.getInstance(appContext).enqueueUniqueWork(
                workName(id),
                ExistingWorkPolicy.KEEP,
                request,
            )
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
        val currentState = OfflineMixExportJobStore.readState(appContext, jobId)
        if (OfflineMixExportJobStore.isTerminal(currentState) || currentState?.status == "publishing") return
        OfflineMixExportJobStore.updateState(
            appContext,
            jobId,
            OfflineMixExportJobStore.State("cancel_requested"),
        )
        WorkManager.getInstance(appContext).cancelUniqueWork(workName(jobId))
    }

    internal fun workName(jobId: String): String = "resonate_mix_export_$jobId"
}
