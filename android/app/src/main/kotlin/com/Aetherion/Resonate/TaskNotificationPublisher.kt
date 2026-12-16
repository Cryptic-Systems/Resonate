package com.Aetherion.Resonate

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import androidx.work.ForegroundInfo
import io.flutter.plugin.common.MethodChannel

internal object TaskNotificationPublisher {
    private const val CHANNEL_ID = "resonate_task_activity_v1"
    private const val CHANNEL_NAME = "Resonate task activity"

    internal fun notificationId(taskId: String): Int = taskId.hashCode() and 0x7fffffff

    fun update(
        context: Context,
        taskId: String,
        title: String,
        detail: String,
        status: String,
        ongoing: Boolean,
        progress: Int?,
        progressMax: Int?,
        result: MethodChannel.Result,
    ) {
        try {
            result.success(post(context, taskId, title, detail, status, ongoing, progress, progressMax))
        } catch (error: Throwable) {
            result.error("TASK_NOTIFICATION_FAILED", error.message, null)
        }
    }

    /** Builds the mandatory notification used while a WorkManager export runs as a foreground task. */
    fun foregroundInfo(
        context: Context,
        taskId: String,
        title: String,
        detail: String,
    ): ForegroundInfo {
        require(taskId.isNotBlank() && taskId.length <= 80)
        ensureChannel(context)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle(title)
            .setContentText(detail)
            .setStyle(Notification.BigTextStyle().bigText(detail))
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setPriority(Notification.PRIORITY_LOW)
            .setProgress(0, 0, true)
            .build()
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ForegroundInfo(
                notificationId(taskId),
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            ForegroundInfo(notificationId(taskId), notification)
        }
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, CHANNEL_NAME, NotificationManager.IMPORTANCE_LOW).apply {
                        description = "Progress and completion updates for library, analysis and recovery tasks."
                        setShowBadge(false)
                    },
                )
            }
        }
    }

    /** Posts a task notification from either a MethodChannel call or WorkManager. */
    fun post(
        context: Context,
        taskId: String,
        title: String,
        detail: String,
        status: String,
        ongoing: Boolean,
        progress: Int? = null,
        progressMax: Int? = null,
    ): Boolean {
        require(taskId.isNotBlank() && taskId.length <= 80)
        require(title.isNotBlank() && title.length <= 80)
        require(detail.length <= 240)
        require(status in setOf("running", "paused", "completed", "failed", "cancelled"))
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }

        ensureChannel(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle(title)
            .setContentText(detail)
            .setStyle(Notification.BigTextStyle().bigText(detail))
            .setOnlyAlertOnce(true)
            .setOngoing(ongoing)
            .setAutoCancel(!ongoing)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setPriority(Notification.PRIORITY_LOW)
            .apply {
                if (progress != null && progressMax != null && progressMax > 0) {
                    setProgress(progressMax, progress.coerceIn(0, progressMax), false)
                } else if (ongoing) {
                    setProgress(0, 0, true)
                }
            }
            .build()
        manager.notify(notificationId(taskId), notification)
        return true
    }

    fun cancel(context: Context, taskId: String, result: MethodChannel.Result) {
        if (taskId.isBlank() || taskId.length > 80) {
            result.error("TASK_NOTIFICATION_INVALID_ID", "Task identifier is invalid.", null)
            return
        }
        try {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.cancel(notificationId(taskId))
            result.success(true)
        } catch (error: Throwable) {
            result.error("TASK_NOTIFICATION_CANCEL_FAILED", error.message, null)
        }
    }
}
