package com.Aetherion.Resonate.media

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.MethodChannel

/**
 * Handles runtime audio and notification permission requests for Resonate.
 * Keeps the request-code bookkeeping and result callbacks out of MainActivity.
 */
class PermissionHelper(private val activity: Activity) {

    companion object {
        const val AUDIO_REQUEST_CODE = 6167
        const val NOTIFICATION_REQUEST_CODE = 6169
        const val VISUALIZATION_REQUEST_CODE = 6171

        // Permission dialogs can outlive an Activity configuration instance.
        // Keep their Flutter callbacks until the recreated Activity receives
        // onRequestPermissionsResult.
        var audioResult: MethodChannel.Result? = null
        var notificationResult: MethodChannel.Result? = null
        var visualizationResult: MethodChannel.Result? = null
    }

    fun failPendingRequests() {
        audioResult?.error("ACTIVITY_DESTROYED", "The permission request was interrupted because Resonate closed.", null)
        notificationResult?.error("ACTIVITY_DESTROYED", "The permission request was interrupted because Resonate closed.", null)
        visualizationResult?.error("ACTIVITY_DESTROYED", "The permission request was interrupted because Resonate closed.", null)
        audioResult = null
        notificationResult = null
        visualizationResult = null
    }

    fun audioPermission(): String =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    fun hasAudioPermission(): Boolean =
        activity.checkSelfPermission(audioPermission()) == PackageManager.PERMISSION_GRANTED

    /**
     * Returns independent capability states. Optional microphone and notification
     * permissions must never be treated as prerequisites for core media access.
     */
    fun permissionStatus(): Map<String, Any> = mapOf(
        "sdkInt" to Build.VERSION.SDK_INT,
        "audioLibrary" to hasAudioPermission(),
        "microphone" to (
            activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED
            ),
        "notifications" to (
            Build.VERSION.SDK_INT < 33 ||
                activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            ),
        "coreMediaAvailable" to hasAudioPermission(),
    )

    fun requestAudioPermission(result: MethodChannel.Result) {
        if (hasAudioPermission()) {
            result.success(true)
            return
        }
        if (audioResult != null) {
            result.error("REQUEST_IN_PROGRESS", "An audio permission request is already pending.", null)
            return
        }
        audioResult = result
        try {
            activity.requestPermissions(arrayOf(audioPermission()), AUDIO_REQUEST_CODE)
        } catch (error: Exception) {
            audioResult = null
            result.error("PERMISSION_REQUEST_FAILED", error.message, null)
        }
    }

    fun requestVisualizationPermission(result: MethodChannel.Result) {
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        if (visualizationResult != null) {
            result.error("REQUEST_IN_PROGRESS", "A visualization permission request is already pending.", null)
            return
        }
        visualizationResult = result
        try {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), VISUALIZATION_REQUEST_CODE)
        } catch (error: Exception) {
            visualizationResult = null
            result.error("PERMISSION_REQUEST_FAILED", error.message, null)
        }
    }

    fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 33 ||
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        if (notificationResult != null) {
            result.error("REQUEST_IN_PROGRESS", "A notification permission request is already pending.", null)
            return
        }
        notificationResult = result
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_REQUEST_CODE,
            )
        } catch (error: Exception) {
            notificationResult = null
            result.error("PERMISSION_REQUEST_FAILED", error.message, null)
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ) {
        when (requestCode) {
            AUDIO_REQUEST_CODE -> {
                audioResult?.success(
                    grantResults.isNotEmpty() &&
                        grantResults[0] == PackageManager.PERMISSION_GRANTED,
                )
                audioResult = null
            }
            VISUALIZATION_REQUEST_CODE -> {
                visualizationResult?.success(
                    grantResults.isNotEmpty() &&
                        grantResults[0] == PackageManager.PERMISSION_GRANTED,
                )
                visualizationResult = null
            }
            NOTIFICATION_REQUEST_CODE -> {
                notificationResult?.success(
                    grantResults.isNotEmpty() &&
                        grantResults[0] == PackageManager.PERMISSION_GRANTED,
                )
                notificationResult = null
            }
        }
    }
}
