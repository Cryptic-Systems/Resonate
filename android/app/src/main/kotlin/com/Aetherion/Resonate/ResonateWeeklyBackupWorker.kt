package com.Aetherion.Resonate

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject

/**
 * Weekly recovery backups remain deliberately paused until the native writer
 * emits the same authenticated encrypted format as manual backups. Keeping
 * this worker inert also prevents already-enqueued pre-migration work from
 * publishing plaintext snapshots after an app upgrade.
 */
class ResonateWeeklyBackupWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {
    companion object {
        const val UNIQUE_WORK_NAME = "resonate_weekly_recovery_backup"
        const val KEY_TREE_URI = "tree_uri"
        const val KEY_INCLUDE_PROGRESS = "include_progress"
        private const val STATUS_PREFS = "FlutterSharedPreferences"
        private const val STATUS_KEY = "flutter.resonate_backup_worker_status_v1"
    }

    private fun recordPausedStatus() {
        val value = JSONObject()
            .put("status", "paused")
            .put("at", System.currentTimeMillis())
            .put(
                "detail",
                "Weekly backup is paused until the encrypted portable snapshot writer is enabled.",
            )
        applicationContext.getSharedPreferences(STATUS_PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(STATUS_KEY, value.toString())
            .commit()
    }

    override fun doWork(): Result {
        recordPausedStatus()
        return Result.failure()
    }
}
