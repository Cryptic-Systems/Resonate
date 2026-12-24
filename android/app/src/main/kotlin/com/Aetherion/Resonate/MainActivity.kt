package com.Aetherion.Resonate

import com.Aetherion.Resonate.export.OfflineId3Tag
import com.Aetherion.Resonate.export.OfflineMixExportJobStore
import com.Aetherion.Resonate.export.OfflineMixExportScheduler

import android.app.Activity
import android.content.Intent
import android.content.ContentUris
import android.os.Build
import android.provider.MediaStore
import android.provider.OpenableColumns
import java.io.ByteArrayOutputStream
import android.net.Uri
import android.media.AudioManager
import android.database.sqlite.SQLiteDatabase
import androidx.documentfile.provider.DocumentFile
import android.provider.DocumentsContract
import android.provider.Settings
import com.Aetherion.Resonate.export.OfflineMixRenderPlan
import com.Aetherion.Resonate.media.PermissionHelper
import com.Aetherion.Resonate.media.Media3PlaybackBridge
import com.Aetherion.Resonate.media.AudioCommunicationGuard
import com.aetherion.resonate.dsp.DspEngineJni
import com.aetherion.resonate.dsp.AcousticCalibrationCapture
import com.aetherion.resonate.dsp.AcousticCalibrationProfileStore
import com.aetherion.resonate.dsp.DspEngineRegistry
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.nio.charset.StandardCharsets
import java.util.concurrent.Executors
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    private companion object {
        // Must match DatabaseHelper._databaseVersion in lib/services/database_helper.dart.
        const val MIN_SUPPORTED_RESTORE_DATABASE_VERSION = 11
        const val CURRENT_RESTORE_DATABASE_VERSION = 11

        // FlutterEngine and MethodChannel.Result survive Activity configuration
        // recreation. Keep outstanding external-picker callbacks with the
        // process rather than the outgoing Activity instance.
        var folderResult: MethodChannel.Result? = null
        var diagnosticFileResult: MethodChannel.Result? = null
        var backupFolderResult: MethodChannel.Result? = null
        var pendingDiagnosticBytes: ByteArray? = null
        var pendingDiagnosticMime: String = "application/json"
    }

    /**
     * JSONObject.similar is not present in every Android org.json implementation.
     * Compare parsed JSON recursively so object key ordering is irrelevant while
     * array ordering and primitive values remain significant.
     */
    private fun readLyricsSidecar(audioUriString: String, extension: String): String? {
        if (extension != "lrc" && extension != "txt") return null
        val audioUri = Uri.parse(audioUriString)
        if (audioUri.scheme != "content") {
            val audioFile = if (audioUri.scheme == "file") File(audioUri.path ?: return null) else File(audioUriString)
            val sidecar = File(audioFile.parentFile, "${audioFile.nameWithoutExtension}.$extension")
            return if (sidecar.isFile && sidecar.length() <= 1024L * 1024L) sidecar.readText(Charsets.UTF_8) else null
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val projection = arrayOf(OpenableColumns.DISPLAY_NAME, MediaStore.MediaColumns.RELATIVE_PATH)
            val metadata = contentResolver.query(audioUri, projection, null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) null else {
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val pathIndex = cursor.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH)
                    if (nameIndex < 0) null else Pair(
                        cursor.getString(nameIndex),
                        if (pathIndex >= 0) cursor.getString(pathIndex) else null,
                    )
                }
            } ?: return null
            val relativePath = metadata.second ?: return null
            val sidecarName = metadata.first.substringBeforeLast('.', metadata.first) + ".$extension"
            val filesUri = MediaStore.Files.getContentUri("external")
            val projectionIds = arrayOf(MediaStore.MediaColumns._ID)
            val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ?"
            val sidecarUri = contentResolver.query(
                filesUri, projectionIds, selection, arrayOf(sidecarName, relativePath), null,
            )?.use { cursor ->
                if (!cursor.moveToFirst()) null else ContentUris.withAppendedId(filesUri, cursor.getLong(0))
            } ?: return null
            return contentResolver.openInputStream(sidecarUri)?.use { input ->
                val output = ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                var total = 0
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    if (total > 1024 * 1024) return null
                    output.write(buffer, 0, count)
                }
                output.toString(Charsets.UTF_8.name())
            }
        }
        val path = contentResolver.query(audioUri, arrayOf("_data"), null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) null else cursor.getString(0)
        } ?: return null
        val audioFile = File(path)
        val sidecar = File(audioFile.parentFile, "${audioFile.nameWithoutExtension}.$extension")
        return if (sidecar.isFile && sidecar.length() <= 1024L * 1024L) sidecar.readText(Charsets.UTF_8) else null
    }

    private fun jsonValuesEqual(left: Any?, right: Any?): Boolean {
        if (left is org.json.JSONObject && right is org.json.JSONObject) {
            val leftKeys = left.keys().asSequence().toSet()
            val rightKeys = right.keys().asSequence().toSet()
            if (leftKeys != rightKeys) return false
            return leftKeys.all { key -> jsonValuesEqual(left.opt(key), right.opt(key)) }
        }
        if (left is org.json.JSONArray && right is org.json.JSONArray) {
            if (left.length() != right.length()) return false
            return (0 until left.length()).all { index ->
                jsonValuesEqual(left.opt(index), right.opt(index))
            }
        }
        return left == right || (left != null && right != null && left.toString() == right.toString())
    }

    private val channelName = "com.aetherion.resonate/media_store"
    private val folderRequestCode = 6168
    private val diagnosticFileRequestCode = 6170
    private val backupFolderRequestCode = 6171
    private val permissionHelper by lazy { PermissionHelper(this) }
    private val effectsChannelHandler = AudioEffectsChannelHandler.shared
    private var media3PlaybackBridge: Media3PlaybackBridge? = null
    // Activity properties are initialized before Android attaches the base Context.
    // Defer handler construction until the first platform-channel use, when the
    // Activity has a valid applicationContext; the handler stores only that app scope.
    private val pcmAnalysisHandler by lazy(LazyThreadSafetyMode.NONE) {
        PcmAnalysisHandler(applicationContext)
    }
    private val folderScanHandler = FolderScanHandler(this) { permissionHelper.hasAudioPermission() }
    private val psychicAnalysisExecutor = Executors.newSingleThreadExecutor()
    private val psychicCalibrationExecutor = Executors.newSingleThreadExecutor()
    // SAF providers can block for seconds while querying cloud/removable storage.
    // Serialize backup I/O away from Flutter's platform/UI thread.
    private val backupIoExecutor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "ResonateBackupIO").apply { isDaemon = true }
    }
    private val exportPlanExecutor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "ResonateExportPlan").apply { isDaemon = true }
    }
    private val lyricsIoExecutor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "ResonateLyricsIO").apply { isDaemon = true }
    }

    private fun runBackupIo(
        originalResult: MethodChannel.Result,
        operation: (MethodChannel.Result) -> Unit,
    ) {
        backupIoExecutor.execute {
            val mainThreadResult = object : MethodChannel.Result {
                override fun success(value: Any?) {
                    runOnUiThread { originalResult.success(value) }
                }
                override fun error(code: String, message: String?, details: Any?) {
                    runOnUiThread { originalResult.error(code, message, details) }
                }
                override fun notImplemented() {
                    runOnUiThread { originalResult.notImplemented() }
                }
            }
            try {
                operation(mainThreadResult)
            } catch (error: Throwable) {
                mainThreadResult.error("BACKUP_IO_FAILED", error.message, null)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Recover the narrow crash window between durable descriptor creation
        // and WorkManager accepting the corresponding request. Existing active
        // WorkManager requests are left untouched by the scheduler.
        exportPlanExecutor.execute {
            OfflineMixExportScheduler.recoverPendingJobs(applicationContext)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "updateTaskNotification" -> TaskNotificationPublisher.update(
                    applicationContext,
                    call.argument<String>("taskId") ?: "",
                    call.argument<String>("title") ?: "",
                    call.argument<String>("detail") ?: "",
                    call.argument<String>("status") ?: "running",
                    call.argument<Boolean>("ongoing") ?: false,
                    call.argument<Number>("progress")?.toInt(),
                    call.argument<Number>("progressMax")?.toInt(),
                    result,
                )
                "cancelTaskNotification" -> TaskNotificationPublisher.cancel(
                    applicationContext,
                    call.argument<String>("taskId") ?: "",
                    result,
                )
                "getAppVersion" -> result.success("${BuildConfig.VERSION_NAME}+${BuildConfig.VERSION_CODE}")
                "getPermissionStatus" -> result.success(permissionHelper.permissionStatus())
                "requestAudioPermission" -> permissionHelper.requestAudioPermission(result)
                "requestVisualizationPermission" -> permissionHelper.requestVisualizationPermission(result)
                "requestNotificationPermission" -> permissionHelper.requestNotificationPermission(result)
                "openAppNotificationSettings" -> {
                    try {
                        val intent = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            }
                        } else {
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (error: Throwable) {
                        result.error("NOTIFICATION_SETTINGS_FAILED", error.message, null)
                    }
                }
                "isCommunicationActive" -> {
                    val audioManager = getSystemService(AUDIO_SERVICE) as AudioManager
                    result.success(AudioCommunicationGuard.isActive(audioManager.mode))
                }
                "getSystemVolume" -> getSystemVolume(result)
                "setSystemVolume" -> setSystemVolume(call.argument<Double>("value") ?: 1.0, result)
                "pickFolder" -> pickFolder(result)
                "pickBackupFolder" -> pickBackupFolder(result)
                "setBackupPassphrase" -> {
                    try {
                        BackupPassphraseVault.save(applicationContext, call.argument<String>("passphrase") ?: "")
                        result.success(true)
                    } catch (error: Throwable) {
                        result.error("BACKUP_PASSPHRASE_SAVE_FAILED", error.message, null)
                    }
                }
                "getBackupPassphrase" -> {
                    try {
                        result.success(BackupPassphraseVault.load(applicationContext))
                    } catch (error: Throwable) {
                        result.error("BACKUP_PASSPHRASE_READ_FAILED", error.message, null)
                    }
                }
                "clearBackupPassphrase" -> {
                    try {
                        BackupPassphraseVault.clear(applicationContext)
                        result.success(true)
                    } catch (error: Throwable) {
                        result.error("BACKUP_PASSPHRASE_CLEAR_FAILED", error.message, null)
                    }
                }
                "saveDiagnosticReport" -> saveDiagnosticReport(call.argument<String>("fileName") ?: "resonate-diagnostics.json", call.argument<ByteArray>("bytes") ?: ByteArray(0), result)
                "publishBackupSnapshot" -> runBackupIo(result) { backupResult -> publishBackupSnapshot(
                    call.argument<String>("treeUri") ?: "",
                    call.argument<String>("pendingName") ?: "",
                    call.argument<String>("snapshotName") ?: "",
                    call.argument<String>("passphrase"),
                    backupResult,
                ) }
                "discardBackupSnapshot" -> runBackupIo(result) { backupResult -> discardBackupSnapshot(
                    call.argument<String>("treeUri") ?: "",
                    call.argument<String>("pendingName") ?: "",
                    backupResult,
                ) }
                "pruneBackupSnapshots" -> runBackupIo(result) { backupResult -> pruneBackupSnapshots(
                    call.argument<String>("treeUri") ?: "",
                    call.argument<Int>("keepCount") ?: 30,
                    backupResult,
                ) }
                "listBackupSnapshots" -> runBackupIo(result) { backupResult -> listBackupSnapshots(
                    call.argument<String>("treeUri") ?: "",
                    backupResult,
                ) }
                "readBackupJson" -> runBackupIo(result) { backupResult -> readBackupJson(
                    call.argument<String>("treeUri") ?: "",
                    call.argument<String>("snapshotName") ?: "",
                    call.argument<String>("relativePath") ?: "",
                    backupResult,
                ) }
                "restoreBackupDatabase" -> runBackupIo(result) { backupResult -> restoreBackupDatabase(
                    call.argument<String>("treeUri") ?: "",
                    call.argument<String>("snapshotName") ?: "",
                    backupResult,
                ) }
                "rollbackBackupDatabase" -> runBackupIo(result, ::rollbackBackupDatabase)
                "recoverInterruptedBackupDatabaseRestore" -> runBackupIo(result, ::recoverInterruptedBackupDatabaseRestore)
                "finalizeBackupDatabaseRestore" -> runBackupIo(result, ::finalizeBackupDatabaseRestore)
                "getBackupCapabilities" -> getBackupCapabilities(result)
                "setWeeklyBackupSchedule" -> setWeeklyBackupSchedule(
                    call.argument<Boolean>("enabled") ?: false,
                    call.argument<String>("treeUri") ?: "",
                    call.argument<Boolean>("includeProgress") ?: false,
                    result,
                )
                "writeBackupFile" -> runBackupIo(result) { backupResult -> writeBackupFile(
                    call.argument<String>("treeUri") ?: "",
                    call.argument<String>("relativePath") ?: "",
                    call.argument<String>("mimeType") ?: "application/octet-stream",
                    call.argument<ByteArray>("bytes") ?: ByteArray(0),
                    backupResult,
                ) }
                "writeBackupEncryptedDatabaseFromPath" -> runBackupIo(result) { backupResult -> writeBackupEncryptedDatabaseFromPath(
                    call.argument<String>("treeUri") ?: "",
                    call.argument<String>("relativePath") ?: "",
                    call.argument<String>("mimeType") ?: "application/octet-stream",
                    call.argument<String>("sourcePath") ?: "",
                    call.argument<String>("passphrase") ?: "",
                    backupResult,
                ) }
                "writeBackupFileFromPath" -> runBackupIo(result) { backupResult -> writeBackupFileFromPath(
                    call.argument<String>("treeUri") ?: "",
                    call.argument<String>("relativePath") ?: "",
                    call.argument<String>("mimeType") ?: "application/octet-stream",
                    call.argument<String>("sourcePath") ?: "",
                    backupResult,
                ) }
                "readLyricsSidecar" -> {
                    val audioUri = call.argument<String>("uri") ?: ""
                    val extension = call.argument<String>("extension") ?: ""
                    lyricsIoExecutor.execute {
                        val lyrics = try { readLyricsSidecar(audioUri, extension) } catch (_: Throwable) { null }
                        runOnUiThread { result.success(lyrics) }
                    }
                }
                "validateOfflineMixRenderPlan" -> {
                    val planJson = call.argument<String>("planJson") ?: ""
                    exportPlanExecutor.execute {
                        try {
                            val plan = OfflineMixRenderPlan.fromJson(planJson)
                            runOnUiThread {
                                result.success(
                                    mapOf(
                                        "valid" to true,
                                        "sampleRate" to plan.sampleRate,
                                        "totalFrames" to plan.totalFrames,
                                        "trackCount" to plan.tracks.size,
                                        "transitionCount" to plan.transitions.size,
                                    ),
                                )
                            }
                        } catch (error: Throwable) {
                            runOnUiThread {
                                result.error(
                                    "INVALID_OFFLINE_MIX_RENDER_PLAN",
                                    error.message ?: "Offline mix render plan validation failed.",
                                    null,
                                )
                            }
                        }
                    }
                }
                "enqueueOfflineMixExport" -> {
                    val planJson = call.argument<String>("planJson") ?: ""
                    val metadata = call.argument<Map<String, Any?>>("metadata") ?: emptyMap()
                    val title = metadata["title"] as? String ?: ""
                    val album = metadata["album"] as? String ?: ""
                    val artists = (metadata["artists"] as? List<*>)?.filterIsInstance<String>() ?: emptyList()
                    val trackListing = (metadata["trackListing"] as? List<*>)?.filterIsInstance<String>() ?: emptyList()
                    val encoder = metadata["encoder"] as? String ?: "Resonate"
                    val bitrate = call.argument<Number>("bitrateKbps")?.toInt() ?: 320
                    val displayName = call.argument<String>("displayName") ?: ""
                    exportPlanExecutor.execute {
                        try {
                            val jobId = OfflineMixExportScheduler.enqueue(
                                applicationContext,
                                planJson,
                                OfflineId3Tag.Metadata(title, artists, album, trackListing, encoder),
                                bitrate,
                                displayName,
                            )
                            runOnUiThread { result.success(mapOf("jobId" to jobId, "status" to "queued")) }
                        } catch (error: Throwable) {
                            runOnUiThread {
                                result.error("OFFLINE_MIX_EXPORT_ENQUEUE_FAILED", error.message, null)
                            }
                        }
                    }
                }
                "cancelOfflineMixExport" -> {
                    val jobId = call.argument<String>("jobId") ?: ""
                    exportPlanExecutor.execute {
                        try {
                            OfflineMixExportScheduler.cancel(applicationContext, jobId)
                            runOnUiThread { result.success(true) }
                        } catch (error: Throwable) {
                            runOnUiThread { result.error("OFFLINE_MIX_EXPORT_CANCEL_FAILED", error.message, null) }
                        }
                    }
                }
                "listOfflineMixExports" -> {
                    exportPlanExecutor.execute {
                        try {
                            val entries = OfflineMixExportJobStore.listEntries(applicationContext).map { entry ->
                                mapOf(
                                    "jobId" to entry.id,
                                    "status" to entry.state.status,
                                    "renderedFrames" to entry.state.renderedFrames,
                                    "totalFrames" to entry.state.totalFrames,
                                    "detail" to entry.state.detail,
                                    "outputUri" to entry.state.outputUri,
                                    "displayName" to entry.state.displayName,
                                    "createdAtEpochMs" to entry.state.createdAtEpochMs,
                                )
                            }
                            runOnUiThread { result.success(entries) }
                        } catch (error: Throwable) {
                            runOnUiThread { result.error("OFFLINE_MIX_EXPORT_LIST_FAILED", error.message, null) }
                        }
                    }
                }
                "getOfflineMixExportStatus" -> {
                    val jobId = call.argument<String>("jobId") ?: ""
                    exportPlanExecutor.execute {
                        try {
                            val state = OfflineMixExportJobStore.readState(applicationContext, jobId)
                            runOnUiThread {
                                result.success(
                                    state?.let {
                                        mapOf(
                                            "status" to it.status,
                                            "renderedFrames" to it.renderedFrames,
                                            "totalFrames" to it.totalFrames,
                                            "detail" to it.detail,
                                            "outputUri" to it.outputUri,
                                        )
                                    },
                                )
                            }
                        } catch (error: Throwable) {
                            runOnUiThread { result.error("OFFLINE_MIX_EXPORT_STATUS_FAILED", error.message, null) }
                        }
                    }
                }
                "scanAudioPage" -> folderScanHandler.scanAudioPageAsync(call.argument<List<String>>("folders") ?: emptyList(), call.argument<Int>("minimumDurationMs") ?: 30000, call.argument<Number>("afterId")?.toLong() ?: 0L, call.argument<Int>("pageSize") ?: 200, call.argument<Boolean>("includeNonMusic") ?: false, result)
                "scanAudio" -> result.success(folderScanHandler.scanAudio(call.argument<List<String>>("folders") ?: emptyList(), call.argument<Int>("minimumDurationMs") ?: 30000, call.argument<Boolean>("includeNonMusic") ?: false))
                "scanModeFolder" -> folderScanHandler.scanModeFolderAsync(call.argument<String>("folderUri") ?: "", result)
                "getAudioSize" -> result.success(folderScanHandler.getAudioSize(call.argument<List<String>>("folders") ?: emptyList()))
                "readMediaHead" -> pcmAnalysisHandler.readMediaHead(
                    call.argument<String>("uri") ?: "",
                    call.argument<Int>("maxBytes") ?: (512 * 1024),
                    result,
                )
                "extractPcmWindow" -> pcmAnalysisHandler.extractPcmWindow(
                    call.argument<String>("uri") ?: "",
                    (call.argument<Number>("maxSeconds") ?: 12.0).toDouble(),
                    (call.argument<Number>("startMs") ?: 0).toLong(),
                    result,
                )
                "probeMaxBassGainDb" -> pcmAnalysisHandler.probeMaxBassGainDb(
                    call.argument<ByteArray>("pcm16") ?: ByteArray(0),
                    call.argument<Int>("channels") ?: 0,
                    call.argument<Int>("sampleRate") ?: 0,
                    (call.argument<Number>("shelfFreqHz") ?: 80.0).toFloat(),
                    (call.argument<Number>("ceilingDb") ?: -0.1).toFloat(),
                    (call.argument<Number>("marginDb") ?: 1.0).toFloat(),
                    result,
                )
                "psychicCalibrationRun" -> {
                    val routeIdentity = call.argument<Number>("routeIdentity")?.toLong() ?: 0L
                    val microphoneGranted = permissionHelper.permissionStatus()["microphone"] == true
                    if (!microphoneGranted) {
                        result.error("PSYCHIC_MICROPHONE_PERMISSION_REQUIRED",
                            "Grant microphone permission before starting acoustic calibration.", null)
                    } else if (!DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity)) {
                        result.error("PSYCHIC_CALIBRATION_ROUTE_MISMATCH",
                            "The selected output route is not current. Refresh the output device and retry.", null)
                    } else {
                        psychicCalibrationExecutor.execute {
                            try {
                                val profile = AcousticCalibrationCapture.run(this, routeIdentity)
                                runOnUiThread {
                                    result.success(mapOf(
                                        "correctionsDb" to profile.correctionsDb.toList(),
                                        "confidence" to profile.confidence,
                                        "measurementCount" to profile.measurementCount,
                                        "routeIdentity" to profile.routeIdentity,
                                    ))
                                }
                            } catch (error: Throwable) {
                                runOnUiThread {
                                    result.error("PSYCHIC_CALIBRATION_FAILED",
                                        error.message ?: "Acoustic calibration failed.", null)
                                }
                            }
                        }
                    }
                }
                "psychicCalibrationReset" -> {
                    DspEngineJni.nativeResetAcousticCalibration()
                    result.success(true)
                }
                "psychicCalibrationAddMeasurement" -> {
                    val routeIdentity = call.argument<Number>("routeIdentity")?.toLong() ?: 0L
                    val confidence = call.argument<Number>("confidence")?.toFloat() ?: 0f
                    val bands = call.argument<List<Number>>("measuredBandsDb")
                        ?.map { it.toFloat() }?.toFloatArray()
                    if (!DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity) ||
                        bands == null || bands.size != 8 ||
                        bands.any { !it.isFinite() || it !in -100f..0f } ||
                        !confidence.isFinite() || confidence !in 0.5f..1f
                    ) {
                        result.error("PSYCHIC_CALIBRATION_ROUTE_OR_MEASUREMENT_INVALID",
                            "Calibration measurement is invalid or the output route changed.", null)
                    } else {
                        result.success(DspEngineJni.nativeAddAcousticCalibrationMeasurement(
                            bands, confidence, routeIdentity,
                        ))
                    }
                }
                "psychicCalibrationFinalize" -> {
                    val routeIdentity = call.argument<Number>("routeIdentity")?.toLong() ?: 0L
                    val target = call.argument<List<Number>>("targetBandsDb")
                        ?.map { it.toFloat() }?.toFloatArray()
                    if (!DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity) ||
                        target == null || target.size != 8 ||
                        target.any { !it.isFinite() || it !in -24f..24f }
                    ) {
                        result.error("PSYCHIC_CALIBRATION_ROUTE_OR_TARGET_INVALID",
                            "Calibration target is invalid or the output route changed.", null)
                    } else {
                        val values = DspEngineJni.nativeFinalizeAcousticCalibration(target, routeIdentity)
                        if (values == null || values.size != 10 ||
                            !DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity)
                        ) {
                            result.error("PSYCHIC_CALIBRATION_FINALIZE_FAILED",
                                "Calibration did not produce a valid route-matched profile.", null)
                        } else {
                            val profile = AcousticCalibrationProfileStore.Profile(
                                correctionsDb = values.copyOfRange(0, 8),
                                confidence = values[8],
                                measurementCount = values[9].toInt(),
                                routeIdentity = routeIdentity,
                            )
                            if (AcousticCalibrationProfileStore.save(this, profile)) {
                                result.success(mapOf(
                                    "correctionsDb" to profile.correctionsDb.toList(),
                                    "confidence" to profile.confidence,
                                    "measurementCount" to profile.measurementCount,
                                    "routeIdentity" to profile.routeIdentity,
                                ))
                            } else {
                                result.error("PSYCHIC_CALIBRATION_SAVE_FAILED",
                                    "Calibration profile failed validation or could not be saved.", null)
                            }
                        }
                    }
                }
                "psychicCalibrationGetProfile" -> {
                    val routeIdentity = call.argument<Number>("routeIdentity")?.toLong() ?: 0L
                    val profile = AcousticCalibrationProfileStore.load(this, routeIdentity)
                    result.success(profile?.let {
                        mapOf(
                            "correctionsDb" to it.correctionsDb.toList(),
                            "confidence" to it.confidence,
                            "measurementCount" to it.measurementCount,
                            "routeIdentity" to it.routeIdentity,
                        )
                    })
                }
                "psychicCalibrationClearProfile" -> {
                    val routeIdentity = call.argument<Number>("routeIdentity")?.toLong() ?: 0L
                    AcousticCalibrationProfileStore.clear(this, routeIdentity)
                    DspEngineJni.nativeResetAcousticCalibration()
                    DspEngineRegistry.clearAdaptiveEqPlansAll()
                    result.success(routeIdentity > 0L)
                }
                "psychicAnalyzeTonalWindows" -> {
                    val pcmWindows = call.argument<List<ByteArray>>("pcmWindows")
                    val sampleRates = call.argument<List<Number>>("sampleRates")?.map { it.toFloat() }
                    val channels = call.argument<List<Number>>("channels")?.map { it.toInt() }
                    val startsMs = call.argument<List<Number>>("startsMs")?.map { it.toLong() }
                    val totalBytes = pcmWindows?.sumOf { it.size.toLong() } ?: Long.MAX_VALUE
                    val valid = pcmWindows != null && sampleRates != null &&
                        channels != null && startsMs != null &&
                        pcmWindows.isNotEmpty() && pcmWindows.size <= 8 &&
                        sampleRates.size == pcmWindows.size &&
                        channels.size == pcmWindows.size &&
                        startsMs.size == pcmWindows.size &&
                        totalBytes <= 64L * 1024L * 1024L &&
                        sampleRates.all { it.isFinite() && it in 8000f..384000f } &&
                        channels.all { it in 1..8 } &&
                        startsMs.all { it >= 0L } &&
                        pcmWindows.all { it.isNotEmpty() && it.size <= 16 * 1024 * 1024 }
                    if (!valid) {
                        result.error("PSYCHIC_TONAL_INVALID_INPUT",
                            "Invalid or oversized sampled PCM windows for Tonal analysis.", null)
                    } else {
                        val safePcmWindows = pcmWindows!!
                        val safeSampleRates = sampleRates!!
                        val safeChannels = channels!!
                        val safeStartsMs = startsMs!!
                        psychicAnalysisExecutor.execute {
                            try {
                                val values = DspEngineJni.nativeAnalyzeTonalPcmWindows(
                                    safePcmWindows.toTypedArray(),
                                    safeSampleRates.toFloatArray(),
                                    safeChannels.toIntArray(),
                                    safeStartsMs.toLongArray(),
                                )
                                runOnUiThread {
                                    if (values == null || values.size != safePcmWindows.size * 158) {
                                        result.error("PSYCHIC_TONAL_ANALYSIS_FAILED",
                                            "Psychic could not produce the bounded Tonal window report.", null)
                                    } else {
                                        result.success(values.toList())
                                    }
                                }
                            } catch (error: Throwable) {
                                runOnUiThread {
                                    result.error("PSYCHIC_TONAL_ANALYSIS_FAILED", error.message, null)
                                }
                            }
                        }
                    }
                }
                "psychicAnalyzeTrackMetrics" -> {
                    val stableId = call.argument<String>("stableId").orEmpty()
                    val fileSize = call.argument<Number>("fileSizeBytes")?.toLong() ?: 0L
                    val modifiedTime = call.argument<Number>("modifiedTimeNs")?.toLong() ?: 0L
                    val rms = call.argument<List<Number>>("rmsValues")?.map { it.toFloat() }?.toFloatArray()
                    val peak = call.argument<List<Number>>("peakValues")?.map { it.toFloat() }?.toFloatArray()
                    val bass = call.argument<List<Number>>("bassValues")?.map { it.toFloat() }?.toFloatArray()
                    val bands = call.argument<List<Number>>("bandRmsValues")?.map { it.toFloat() }?.toFloatArray()
                    val durations = call.argument<List<Number>>("durations")?.map { it.toFloat() }?.toFloatArray()
                    val detectedDeviceKind = call.argument<Number>("detectedDeviceKind")?.toInt() ?: 0
                    val detectionConfidence = call.argument<Number>("detectionConfidence")?.toFloat() ?: 0f
                    val hasManualOverride = call.argument<Boolean>("hasManualOverride") ?: false
                    val manualDeviceKind = call.argument<Number>("manualDeviceKind")?.toInt() ?: 0
                    val routeIdentity = call.argument<Number>("routeIdentity")?.toLong() ?: 0L
                    val mode = call.argument<Number>("mode")?.toInt() ?: 0
                    val availableHeadroomDb = call.argument<Number>("availableHeadroomDb")?.toFloat() ?: 0f
                    val safetyMarginDb = call.argument<Number>("safetyMarginDb")?.toFloat() ?: 1f
                    val listenerBassDb = call.argument<Number>("listenerBassDb")?.toFloat() ?: 0f
                    val listenerMidsDb = call.argument<Number>("listenerMidsDb")?.toFloat() ?: 0f
                    val listenerTrebleDb = call.argument<Number>("listenerTrebleDb")?.toFloat() ?: 0f
                    val listenerLoudnessDb = call.argument<Number>("listenerLoudnessDb")?.toFloat() ?: 0f
                    val customBassPriority = call.argument<Number>("customBassPriority")?.toFloat() ?: 0.5f
                    val customMidsPriority = call.argument<Number>("customMidsPriority")?.toFloat() ?: 0.5f
                    val customTreblePriority = call.argument<Number>("customTreblePriority")?.toFloat() ?: 0.5f
                    if (stableId.isBlank() || rms == null || peak == null || bass == null ||
                        bands == null || durations == null || rms.isEmpty() ||
                        rms.size != peak.size || rms.size != bass.size ||
                        rms.size != durations.size || bands.size != rms.size * 8 ||
                        detectedDeviceKind !in 0..10 || manualDeviceKind !in 0..10 ||
                        mode !in 0..5 || !detectionConfidence.isFinite() ||
                        detectionConfidence !in 0f..1f || !availableHeadroomDb.isFinite() ||
                        availableHeadroomDb !in 0f..24f || !safetyMarginDb.isFinite() ||
                        safetyMarginDb !in 0f..12f ||
                        !listenerBassDb.isFinite() || listenerBassDb !in -3f..3f ||
                        !listenerMidsDb.isFinite() || listenerMidsDb !in -3f..3f ||
                        !listenerTrebleDb.isFinite() || listenerTrebleDb !in -3f..3f ||
                        !listenerLoudnessDb.isFinite() || listenerLoudnessDb !in -3f..3f ||
                        !customBassPriority.isFinite() || customBassPriority !in 0f..1f ||
                        !customMidsPriority.isFinite() || customMidsPriority !in 0f..1f ||
                        !customTreblePriority.isFinite() || customTreblePriority !in 0f..1f) {
                        result.error("PSYCHIC_INVALID_INPUT", "Invalid Psychic track analysis metrics or planner context.", null)
                    } else {
                        psychicAnalysisExecutor.execute {
                            try {
                                val calibration = AcousticCalibrationProfileStore.load(this, routeIdentity)
                                val values = DspEngineJni.nativeAnalyzeTrackMetrics(
                                    stableId, fileSize, modifiedTime, rms, peak, bass, bands, durations,
                                    detectedDeviceKind, detectionConfidence, hasManualOverride,
                                    manualDeviceKind, routeIdentity, mode, availableHeadroomDb, safetyMarginDb,
                                    listenerBassDb, listenerMidsDb, listenerTrebleDb, listenerLoudnessDb,
                                    customBassPriority, customMidsPriority, customTreblePriority,
                                    calibration?.correctionsDb,
                                    calibration?.confidence ?: 0f,
                                    calibration?.measurementCount ?: 0,
                                    calibration?.routeIdentity ?: 0L,
                                    calibration != null,
                                )
                                runOnUiThread {
                                    if (values == null || values.size < 71) {
                                        result.error("PSYCHIC_ANALYSIS_FAILED", "Psychic could not produce the complete track report, adaptive EQ plan, and Bass specialist evidence.", null)
                                    } else {
                                        result.success(values.toList())
                                    }
                                }
                            } catch (error: Throwable) {
                                runOnUiThread {
                                    result.error("PSYCHIC_ANALYSIS_FAILED", error.message, null)
                                }
                            }
                        }
                    }
                }
                "psychicTrackCacheStats" -> {
                    psychicAnalysisExecutor.execute {
                        val stats = DspEngineJni.nativeGetTrackCacheStats()
                        runOnUiThread { result.success(stats?.toList() ?: emptyList<Long>()) }
                    }
                }
                "cancelPcmAnalysis" -> pcmAnalysisHandler.cancel(result)
                else -> result.notImplemented()
            }
        }
        effectsChannelHandler.register(flutterEngine.dartExecutor.binaryMessenger)
        media3PlaybackBridge?.release()
        media3PlaybackBridge = Media3PlaybackBridge(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    private fun getSystemVolume(result: MethodChannel.Result) {
        try { val audioManager = getSystemService(AUDIO_SERVICE) as AudioManager; result.success(mapOf("current" to audioManager.getStreamVolume(AudioManager.STREAM_MUSIC), "max" to audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC))) }
        catch (e: Exception) { result.error("SYSTEM_VOLUME_ERROR", e.message, null) }
    }

    private fun setSystemVolume(value: Double, result: MethodChannel.Result) {
        try { val audioManager = getSystemService(AUDIO_SERVICE) as AudioManager; val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC); audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, (value.coerceIn(0.0,1.0)*max).roundToInt(), 0); result.success(true) }
        catch (e: Exception) { result.error("SYSTEM_VOLUME_ERROR", e.message, null) }
    }

    private fun pickFolder(result: MethodChannel.Result) {
        folderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, folderRequestCode)
        } catch (error: Throwable) {
            folderResult = null
            result.error("FOLDER_PICKER_FAILED", error.message, null)
        }
    }

    private fun pickBackupFolder(result: MethodChannel.Result) {
        backupFolderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, backupFolderRequestCode)
        } catch (error: Throwable) {
            backupFolderResult = null
            result.error("BACKUP_FOLDER_PICKER_FAILED", error.message, null)
        }
    }

    private fun saveDiagnosticReport(fileName: String, bytes: ByteArray, result: MethodChannel.Result) {
        if (bytes.isEmpty()) { result.error("EMPTY_REPORT", "Diagnostic report is empty.", null); return }
        diagnosticFileResult = result
        pendingDiagnosticBytes = bytes
        pendingDiagnosticMime = "application/json"
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = pendingDiagnosticMime
            putExtra(Intent.EXTRA_TITLE, if (fileName.endsWith(".json")) fileName else "$fileName.json")
        }
        try { startActivityForResult(intent, diagnosticFileRequestCode) } catch (e: Exception) {
            diagnosticFileResult = null
            pendingDiagnosticBytes = null
            result.error("DOCUMENT_PICKER_FAILED", e.message, null)
        }
    }

    private fun backupSnapshotDirectory(treeUriValue: String, snapshotName: String): androidx.documentfile.provider.DocumentFile {
        require(snapshotName.matches(Regex("(resonate_backup_[A-Za-z0-9T._-]+|weekly_[A-Za-z0-9_-]+)"))) {
            "Invalid backup snapshot name."
        }
        val tree = androidx.documentfile.provider.DocumentFile.fromTreeUri(this, Uri.parse(treeUriValue))
            ?: throw IllegalStateException("Backup folder permission is no longer available.")
        // Prefer a complete direct-child snapshot, then fall back to the
        // legacy Resonate/Backups location even when the new folder exists.
        val candidates = listOfNotNull(
            tree.findFile(snapshotName),
            tree.findFile("Backups")?.findFile(snapshotName),
            tree.findFile("Resonate")?.findFile("Backups")?.findFile(snapshotName),
        )
        return candidates.firstOrNull { it.isDirectory && isCompleteBackupSnapshot(it) }
            ?: throw IllegalStateException("Selected backup snapshot was not found or is incomplete.")
    }

    /** Makes a staged snapshot visible only after every required payload validates. */
    private fun publishBackupSnapshot(
        treeUriValue: String,
        pendingName: String,
        snapshotName: String,
        passphrase: String?,
        result: MethodChannel.Result,
    ) {
        try {
            require(pendingName.matches(Regex("""\.resonate_backup_[A-Za-z0-9T._-]+\.pending"""))) {
                "Invalid pending backup name."
            }
            require(snapshotName.matches(Regex("""resonate_backup_[A-Za-z0-9T._-]+"""))) {
                "Invalid published backup name."
            }
            val tree = DocumentFile.fromTreeUri(this, Uri.parse(treeUriValue))
                ?: throw IllegalStateException("Backup folder permission is unavailable.")
            val backups = tree.findFile("Backups")
                ?: throw IllegalStateException("Backup history folder is missing.")
            val pending = backups.findFile(pendingName)?.takeIf { it.isDirectory }
                ?: throw IllegalStateException("Staged backup folder is missing.")
            require(backups.findFile(snapshotName) == null) { "A backup with this timestamp already exists." }

            fun readJson(parent: DocumentFile, name: String): org.json.JSONObject {
                val file = parent.findFile(name)?.takeIf { it.isFile }
                    ?: throw IllegalStateException("Required backup file $name is missing.")
                val raw = contentResolver.openInputStream(file.uri)?.bufferedReader()?.use { it.readText() }
                    ?: throw IllegalStateException("Could not read backup file $name.")
                return org.json.JSONObject(raw)
            }
            val manifest = readJson(pending, "manifest.json")
            require(manifest.optString("format") == "resonate_recovery_backup" &&
                manifest.optInt("schemaVersion") == 1) { "Backup manifest format is unsupported." }
            require(manifest.optString("encryption") == "AES-256-GCM") {
                "New recovery snapshots must use authenticated AES-256-GCM encryption."
            }
            val encrypted = true
            val recoveryPassphrase = if (encrypted) {
                passphrase?.takeIf { it.length >= 12 }
                    ?: throw IllegalStateException("The recovery passphrase is unavailable for this backup.")
            } else null

            fun readAuthenticatedPayload(folderName: String, fileName: String): org.json.JSONObject {
                val payload = readJson(
                    pending.findFile(folderName) ?: throw IllegalStateException("$folderName folder is missing."),
                    fileName,
                )
                if (!encrypted) return payload
                val context = "$folderName/$fileName"
                val plaintext = ResonateBackupFileCrypto.decryptJsonPayload(
                    payload, recoveryPassphrase!!, context,
                )
                return org.json.JSONObject(String(plaintext, StandardCharsets.UTF_8))
            }

            fun requirePayload(folderName: String, fileName: String) {
                val payload = readAuthenticatedPayload(folderName, fileName)
                val expected = when (fileName) {
                    "general_settings.json" -> "resonate_general_settings"
                    "equalizer.json" -> null
                    "intelligence_settings.json" -> "resonate_intelligence_settings"
                    "intelligence_memory.json" -> "resonate_intelligence_memory"
                    else -> null
                }
                if (expected != null) require(
                    payload.optString("format") == expected && payload.optInt("version") == 1,
                ) {
                    "Backup payload $folderName/$fileName has an unsupported format or version."
                }
                when (fileName) {
                    "general_settings.json" -> require(payload.optJSONObject("settings") != null) {
                        "General settings payload is incomplete."
                    }
                    "equalizer.json" -> {
                        require(
                            payload.optString("format") in setOf("resonate_equalizer_backup", "resonate_equalizer_settings") &&
                                payload.optInt("version") == 1 &&
                                payload.optJSONObject("dsp") != null,
                        ) { "Equalizer payload is invalid or incomplete." }
                    }
                    "intelligence_settings.json" -> require(payload.optJSONObject("settings") != null) {
                        "Intelligence settings payload is incomplete."
                    }
                    "intelligence_memory.json" -> require(payload.optJSONObject("memory") != null) {
                        "Intelligence memory payload is incomplete."
                    }
                }
            }
            requirePayload("Settings", "general_settings.json")
            requirePayload("Equalizer", "equalizer.json")
            requirePayload("Intelligence", "intelligence_settings.json")
            if (encrypted) {
                val authEnvelope = readJson(pending, "manifest.auth.json")
                val authenticatedManifest = org.json.JSONObject(
                    String(
                        ResonateBackupFileCrypto.decryptJsonPayload(
                            authEnvelope, recoveryPassphrase!!, "manifest.auth.json",
                        ),
                        StandardCharsets.UTF_8,
                    ),
                )
                require(jsonValuesEqual(authenticatedManifest, manifest)) {
                    "Backup manifest authentication failed; the snapshot metadata was modified."
                }
            }
            if (manifest.optBoolean("includesProgress")) {
                val progress = pending.findFile("Progress")
                    ?: throw IllegalStateException("Progress folder is missing.")
                val database = progress.findFile("resonate_library.db")?.takeIf { it.isFile }
                    ?: throw IllegalStateException("Progress database is missing.")
                requirePayload("Progress", "intelligence_memory.json")
                val temp = File(cacheDir, "resonate_publish_check_${System.currentTimeMillis()}.db")
                try {
                    if (encrypted) {
                        val recoveryPassphrase = passphrase
                            ?: throw IllegalStateException("The recovery passphrase is unavailable for this backup.")
                        val encryptedSource = File(cacheDir, "resonate_publish_encrypted_${System.currentTimeMillis()}.bin")
                        try {
                            contentResolver.openInputStream(database.uri)?.use { input ->
                                encryptedSource.outputStream().use { output ->
                                    input.copyTo(output, 64 * 1024)
                                    output.fd.sync()
                                }
                            } ?: throw IllegalStateException("Could not read progress database.")
                            require(java.io.BufferedInputStream(encryptedSource.inputStream()).use {
                                ResonateBackupFileCrypto.isEncrypted(it)
                            }) { "The progress database is not encrypted." }
                            ResonateBackupFileCrypto.decryptFile(
                                encryptedSource, temp, recoveryPassphrase, "Progress/resonate_library.db",
                            )
                        } finally {
                            encryptedSource.delete()
                        }
                    } else {
                        contentResolver.openInputStream(database.uri)?.use { input ->
                            temp.outputStream().use { output -> input.copyTo(output); output.fd.sync() }
                        } ?: throw IllegalStateException("Could not read progress database.")
                    }
                    val check = SQLiteDatabase.openDatabase(temp.absolutePath, null, SQLiteDatabase.OPEN_READONLY)
                    try {
                        check.rawQuery("PRAGMA integrity_check", null).use { cursor ->
                            require(cursor.moveToFirst() && cursor.getString(0) == "ok") {
                                "Progress database failed integrity validation."
                            }
                        }
                    } finally { check.close() }
                } finally { temp.delete() }
            }
            // Recheck consent at the native publication boundary. A user may
            // revoke automatic/progress consent while a large snapshot is being
            // encrypted; such a snapshot must never become a visible recovery point.
            val currentBackupPrefs = getSharedPreferences(
                "FlutterSharedPreferences", android.content.Context.MODE_PRIVATE,
            )
            val reason = manifest.optString("reason")
            val automaticRun = reason in setOf(
                "weekly", "settings_changed", "progress_changed", "consent_enabled",
            )
            BackupConsentPublicationPolicy.validate(
                automaticConsentRequired = automaticRun,
                automaticConsentGranted = currentBackupPrefs.getBoolean(
                    "flutter.resonate_backup_consent_v1", false,
                ),
                expectedConsentRevision = manifest.optString("consentRevision", "0"),
                currentConsentRevision = currentBackupPrefs.getString(
                    "flutter.resonate_backup_consent_revision_v1", "0",
                ) ?: "0",
                progressConsentRequired = manifest.optBoolean("includesProgress") && reason != "pre_restore",
                progressConsentGranted = currentBackupPrefs.getBoolean(
                    "flutter.resonate_backup_progress_consent_v1", false,
                ),
                expectedProgressRevision = manifest.optString("progressConsentRevision", "0"),
                currentProgressRevision = currentBackupPrefs.getString(
                    "flutter.resonate_backup_progress_consent_revision_v1", "0",
                ) ?: "0",
                destinationUnchanged = currentBackupPrefs.getString(
                    "flutter.resonate_backup_tree_uri_v1", null,
                ) == treeUriValue,
                passphraseUnchanged = BackupPassphraseVault.load(applicationContext) == recoveryPassphrase,
            )
            if (!pending.renameTo(snapshotName)) {
                throw IllegalStateException("Android could not publish the completed backup snapshot.")
            }
            val published = backups.findFile(snapshotName)
                ?: throw IllegalStateException("Published backup could not be verified.")
            require(published.isDirectory && published.findFile("manifest.json")?.isFile == true) {
                "Published backup is incomplete."
            }
            result.success(snapshotName)
        } catch (error: Throwable) {
            result.error("BACKUP_PUBLISH_FAILED", error.message, null)
        }
    }

    /** Rejects abandoned, malformed, or incomplete folders from restore history. */
    private fun isCompleteBackupSnapshot(snapshot: androidx.documentfile.provider.DocumentFile): Boolean {
        return try {
            val name = snapshot.name ?: return false
            if (!name.matches(Regex("""(resonate_backup_[A-Za-z0-9T._-]+|weekly_[A-Za-z0-9_-]+)"""))) return false
            fun hasFile(folder: String, file: String): Boolean =
                snapshot.findFile(folder)?.findFile(file)?.isFile == true
            val manifestFile = snapshot.findFile("manifest.json")?.takeIf { it.isFile } ?: return false
            val manifest = contentResolver.openInputStream(manifestFile.uri)?.bufferedReader()?.use {
                org.json.JSONObject(it.readText())
            } ?: return false
            val format = manifest.optString("format")
            if (format !in setOf("resonate_recovery_backup", "resonate_weekly_recovery_snapshot") ||
                manifest.optInt("schemaVersion") != 1) return false
            if (manifest.optString("encryption") == "AES-256-GCM" &&
                snapshot.findFile("manifest.auth.json")?.isFile != true) return false
            if (!hasFile("Settings", "general_settings.json") ||
                !hasFile("Equalizer", "equalizer.json") ||
                !hasFile("Intelligence", "intelligence_settings.json")) return false
            if (manifest.optBoolean("includesProgress") &&
                (!hasFile("Progress", "resonate_library.db") ||
                    !hasFile("Progress", "intelligence_memory.json"))) return false
            true
        } catch (_: Throwable) {
            false
        }
    }

    /** Removes only the exact unpublished staging folder for an aborted snapshot. */
    private fun discardBackupSnapshot(
        treeUriValue: String,
        pendingName: String,
        result: MethodChannel.Result,
    ) {
        try {
            require(pendingName.matches(Regex("""\.resonate_backup_[A-Za-z0-9T._-]+\.pending"""))) {
                "Invalid pending backup name."
            }
            val tree = DocumentFile.fromTreeUri(this, Uri.parse(treeUriValue))
                ?: throw IllegalStateException("Backup folder permission is unavailable.")
            val pending = tree.findFile("Backups")?.findFile(pendingName)
            if (pending != null) {
                require(pending.isDirectory) { "Pending backup path is not a directory." }
                fun deleteRecursively(item: DocumentFile) {
                    if (item.isDirectory) item.listFiles().forEach(::deleteRecursively)
                    if (!item.delete()) throw IllegalStateException("Could not remove incomplete backup data.")
                }
                deleteRecursively(pending)
            }
            result.success(true)
        } catch (error: Throwable) {
            result.error("BACKUP_DISCARD_FAILED", error.message, null)
        }
    }

    private fun pruneBackupSnapshots(
        treeUriValue: String,
        keepCount: Int,
        result: MethodChannel.Result,
    ) {
        try {
            val tree = androidx.documentfile.provider.DocumentFile.fromTreeUri(this, Uri.parse(treeUriValue))
                ?: throw IllegalStateException("Backup folder permission is no longer available.")
            // Apply retention across both the current direct-child layout and
            // the legacy Resonate/Backups location so upgrades do not strand
            // old snapshots or allow the combined history to grow indefinitely.
            // Accept all supported selection shapes:
            // 1) the parent folder containing Backups/,
            // 2) the Backups folder itself (common when importing an existing archive),
            // 3) the legacy Resonate/Backups location.
            val backupDirectories = listOfNotNull(
                tree,
                tree.findFile("Backups"),
                tree.findFile("Resonate")?.findFile("Backups"),
            ).distinctBy { it.uri }
            if (backupDirectories.isEmpty()) {
                result.success(0)
                return
            }
            // Pending folders are never restore points; remove abandoned staging after 24 hours.
            val staleBefore = System.currentTimeMillis() - 24L * 60L * 60L * 1000L
            backupDirectories.forEach { directory ->
                directory.listFiles()
                    .filter { it.isDirectory && it.name?.endsWith(".pending") == true && it.lastModified() in 1..staleBefore }
                    .forEach { it.delete() }
            }
            val snapshots = backupDirectories
                .flatMap { it.listFiles().toList() }
                .filter { it.isDirectory && isCompleteBackupSnapshot(it) }
                .sortedByDescending { it.lastModified() }
                .distinctBy { it.name }
            var removed = 0
            snapshots.drop(keepCount.coerceAtLeast(1)).forEach {
                if (it.delete()) removed++
            }
            result.success(removed)
        } catch (error: Throwable) {
            result.error("BACKUP_PRUNE_FAILED", error.message, null)
        }
    }

    private fun listBackupSnapshots(treeUriValue: String, result: MethodChannel.Result) {
        try {
            val tree = androidx.documentfile.provider.DocumentFile.fromTreeUri(this, Uri.parse(treeUriValue))
                ?: throw IllegalStateException("Backup folder permission is no longer available.")
            // Merge the current direct-child location with the legacy location.
            // This keeps older recovery points visible after the folder-layout migration.
            val backupDirectories = listOfNotNull(
                tree.findFile("Backups"),
                tree.findFile("Resonate")?.findFile("Backups"),
            ).distinctBy { it.uri }
            val snapshots = backupDirectories
                .flatMap { it.listFiles().toList() }
                .filter { it.isDirectory && isCompleteBackupSnapshot(it) }
                .distinctBy { it.name }
                .sortedByDescending { it.lastModified() }
                .map {
                    val manifestFile = it.findFile("manifest.json")
                    val manifest = manifestFile?.let { file ->
                        runCatching {
                            contentResolver.openInputStream(file.uri)?.bufferedReader()?.use { reader ->
                                org.json.JSONObject(reader.readText())
                            }
                        }.getOrNull()
                    }
                    mapOf(
                        "name" to it.name.orEmpty(),
                        "createdAt" to it.lastModified(),
                        "hasProgress" to (it.findFile("Progress")?.findFile("resonate_library.db")?.isFile == true),
                        "progressBackupStatus" to manifest?.optString("progressBackupStatus", "unknown"),
                        "encrypted" to (manifest?.optString("encryption") == "AES-256-GCM"),
                        "reason" to manifest?.optString("reason", "weekly"),
                    )
                } ?: emptyList()
            result.success(snapshots)
        } catch (error: Throwable) {
            result.error("BACKUP_LIST_FAILED", error.message, null)
        }
    }

    private fun readBackupJson(
        treeUriValue: String,
        snapshotName: String,
        relativePath: String,
        result: MethodChannel.Result,
    ) {
        try {
            val parts = relativePath.split('/').filter { it.isNotBlank() }
            require(parts.isNotEmpty() && parts.none { it == "." || it == ".." })
            var file = backupSnapshotDirectory(treeUriValue, snapshotName)
            for (part in parts) {
                file = file.findFile(part) ?: throw IllegalStateException("Backup file $relativePath is missing.")
            }
            require(file.isFile)
            val bytes = contentResolver.openInputStream(file.uri)?.use { it.readBytes() }
                ?: throw IllegalStateException("Could not read backup file.")
            result.success(bytes)
        } catch (error: Throwable) {
            result.error("BACKUP_READ_FAILED", error.message, null)
        }
    }

    private fun restoreBackupDatabase(
        treeUriValue: String,
        snapshotName: String,
        result: MethodChannel.Result,
    ) {
        val databaseFile = getDatabasePath("resonate.db")
        val staging = File(databaseFile.parentFile, "resonate.db.restore")
        val previous = File(databaseFile.parentFile, "resonate.db.pre_restore")
        var previousDatabaseStaged = false
        try {
            val snapshot = backupSnapshotDirectory(treeUriValue, snapshotName)
            val source = snapshot.findFile("Progress")
                ?.findFile("resonate_library.db")
                ?: throw IllegalStateException("This backup does not contain analysis progress.")
            val snapshotManifest = snapshot.findFile("manifest.json")?.let { file ->
                contentResolver.openInputStream(file.uri)?.bufferedReader()?.use { org.json.JSONObject(it.readText()) }
            } ?: throw IllegalStateException("The backup manifest is missing.")
            val encrypted = snapshotManifest.optString("encryption") == "AES-256-GCM"
            // New snapshots carry authenticated row-count metadata. Earlier schema-11
            // snapshots remain restorable; their actual counts are still measured
            // and returned, but cannot be compared with a manifest that predates it.
            val expectedDatabase = snapshotManifest.optJSONObject("progressDatabase")
            val expectedSchemaVersion = expectedDatabase?.optInt("schemaVersion", -1) ?: -1
            if (expectedSchemaVersion != -1) {
                require(expectedSchemaVersion == CURRENT_RESTORE_DATABASE_VERSION) {
                    "The saved library schema version $expectedSchemaVersion is not supported; schema 11 is required."
                }
            }
            val expectedRowCounts = expectedDatabase?.optJSONObject("rowCounts")
            if (encrypted) {
                val passphrase = BackupPassphraseVault.load(applicationContext)
                    ?: throw IllegalStateException("Set the recovery passphrase before restoring this progress backup.")
                val encryptedSource = File(cacheDir, "resonate_restore_encrypted_${System.currentTimeMillis()}.bin")
                try {
                    contentResolver.openInputStream(source.uri)?.use { input ->
                        encryptedSource.outputStream().use { output ->
                            input.copyTo(output, 64 * 1024)
                            output.fd.sync()
                        }
                    } ?: throw IllegalStateException("Could not read the saved library database.")
                    require(java.io.BufferedInputStream(encryptedSource.inputStream()).use {
                        ResonateBackupFileCrypto.isEncrypted(it)
                    }) { "The saved library database is not encrypted." }
                    ResonateBackupFileCrypto.decryptFile(
                        encryptedSource, staging, passphrase, "Progress/resonate_library.db",
                    )
                } finally {
                    encryptedSource.delete()
                }
            } else {
                contentResolver.openInputStream(source.uri)?.use { input ->
                    staging.outputStream().use { output -> input.copyTo(output); output.fd.sync() }
                } ?: throw IllegalStateException("Could not read the saved library database.")
            }

            val check = android.database.sqlite.SQLiteDatabase.openDatabase(
                staging.absolutePath, null, android.database.sqlite.SQLiteDatabase.OPEN_READONLY,
            )
            try {
                check.rawQuery("PRAGMA integrity_check", null).use { cursor ->
                    if (!cursor.moveToFirst() || cursor.getString(0) != "ok") {
                        throw IllegalStateException("The saved library database failed integrity validation.")
                    }
                }

                // Keep this upper bound in sync with DatabaseHelper._databaseVersion.
                // This pre-release recovery path intentionally accepts schema 11 only.
                val schemaVersion = check.version
                if (schemaVersion !in MIN_SUPPORTED_RESTORE_DATABASE_VERSION..CURRENT_RESTORE_DATABASE_VERSION) {
                    throw IllegalStateException(
                        "The saved library database schema version $schemaVersion is not supported."
                    )
                }

                val requiredTables = setOf(
                    "songs", "playlists", "playlist_songs", "favorites", "listening_events",
                    "song_dj_analysis", "song_dj_profiles", "dj_waveform_chunks",
                    "dj_waveform_manifests", "dj_mix_projects",
                )
                val presentTables = mutableSetOf<String>()
                check.rawQuery(
                    "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    requiredTables.toTypedArray(),
                ).use { cursor ->
                    while (cursor.moveToNext()) presentTables.add(cursor.getString(0))
                }
                val missingTables = requiredTables - presentTables
                if (missingTables.isNotEmpty()) {
                    throw IllegalStateException(
                        "The saved library database is missing required Resonate tables: $missingTables."
                    )
                }
                for (table in requiredTables) {
                    check.rawQuery("SELECT COUNT(*) FROM $table", null).use { cursor ->
                        require(cursor.moveToFirst()) { "Could not verify saved $table data." }
                        val actual = cursor.getLong(0)
                        if (expectedRowCounts != null) {
                            val expected = expectedRowCounts.optLong(table, -1L)
                            require(expected >= 0L && actual == expected) {
                                "Saved $table data failed verification: expected $expected rows, found $actual."
                            }
                        }
                    }
                }
                require(check.version == CURRENT_RESTORE_DATABASE_VERSION) {
                    "The saved database schema is not version 11."
                }
            } finally {
                check.close()
            }

            File(databaseFile.path + "-wal").delete()
            File(databaseFile.path + "-shm").delete()
            require(!previous.exists()) {
                "A previous restore recovery copy still exists. Restart Resonate to finish recovery before starting another restore."
            }
            if (databaseFile.exists()) {
                if (!databaseFile.renameTo(previous)) {
                    throw IllegalStateException("Could not preserve the current library before restore.")
                }
                previousDatabaseStaged = true
            }
            if (!staging.renameTo(databaseFile)) {
                if (previous.exists()) previous.renameTo(databaseFile)
                throw IllegalStateException("Could not activate the restored library database.")
            }
            val activatedCounts = linkedMapOf<String, Long>()
            val activated = android.database.sqlite.SQLiteDatabase.openDatabase(
                databaseFile.absolutePath, null, android.database.sqlite.SQLiteDatabase.OPEN_READONLY,
            )
            try {
                require(activated.version == CURRENT_RESTORE_DATABASE_VERSION) {
                    "The activated library database is not schema 11."
                }
                val tables = listOf(
                    "songs", "playlists", "playlist_songs", "favorites", "listening_events",
                    "song_dj_analysis", "song_dj_profiles", "dj_waveform_chunks",
                    "dj_waveform_manifests", "dj_mix_projects",
                )
                for (table in tables) {
                    activated.rawQuery("SELECT COUNT(*) FROM $table", null).use { cursor ->
                        require(cursor.moveToFirst()) { "Could not verify activated $table data." }
                        val actual = cursor.getLong(0)
                        if (expectedRowCounts != null) {
                            val expected = expectedRowCounts.optLong(table, -1L)
                            require(expected >= 0L && actual == expected) {
                                "Activated $table data failed verification: expected $expected rows, found $actual."
                            }
                        }
                        activatedCounts[table] = actual
                    }
                }
            } finally {
                activated.close()
            }
            result.success(mapOf(
                "verified" to true,
                "schemaVersion" to CURRENT_RESTORE_DATABASE_VERSION,
                "rowCounts" to activatedCounts,
                "rowCountsCompared" to (expectedRowCounts != null),
            ))
        } catch (error: Throwable) {
            staging.delete()
            if (!databaseFile.exists() && previous.exists()) previous.renameTo(databaseFile)
            // Validation failures happen before the live database is touched.
            // If the old database could not be reactivated after staging, keep
            // the pre-restore copy and ask Dart to run the explicit recovery path.
            val errorCode = if (previousDatabaseStaged && previous.isFile) {
                "BACKUP_DATABASE_RESTORE_RECOVERY_REQUIRED"
            } else {
                "BACKUP_DATABASE_RESTORE_FAILED"
            }
            result.error(errorCode, error.message, null)
        }
    }

    /** Discards the rollback copy only after Dart has applied all restored settings. */
    private fun finalizeBackupDatabaseRestore(result: MethodChannel.Result) {
        try {
            val previous = File(getDatabasePath("resonate.db").parentFile, "resonate.db.pre_restore")
            if (previous.exists() && !previous.delete()) {
                throw IllegalStateException("Could not clean up the committed restore safety copy.")
            }
            result.success(true)
        } catch (error: Throwable) {
            result.error("BACKUP_DATABASE_FINALIZE_FAILED", error.message, null)
        }
    }

    /** Startup recovery for a process killed after DB activation but before restore completion. */
    private fun recoverInterruptedBackupDatabaseRestore(result: MethodChannel.Result) {
        val previous = File(getDatabasePath("resonate.db").parentFile, "resonate.db.pre_restore")
        if (!previous.isFile) {
            // The applying journal is written before native activation. If the
            // process dies during validation, settings application, or before
            // the old DB is staged, there is nothing to roll back. Treat that
            // state as an idempotent no-op so startup can restore preferences.
            // A successful earlier rollback also leaves no previous file.
            result.success(true)
            return
        }
        rollbackBackupDatabase(result)
    }

    /** Restores the database retained by the immediately preceding successful activation. */
    private fun rollbackBackupDatabase(result: MethodChannel.Result) {
        val databaseFile = getDatabasePath("resonate.db")
        val previous = File(databaseFile.parentFile, "resonate.db.pre_restore")
        val failed = File(databaseFile.parentFile, "resonate.db.failed_restore")
        try {
            if (!previous.isFile) {
                throw IllegalStateException("The pre-restore library copy is no longer available.")
            }
            File(databaseFile.path + "-wal").delete()
            File(databaseFile.path + "-shm").delete()
            failed.delete()
            if (databaseFile.exists() && !databaseFile.renameTo(failed)) {
                throw IllegalStateException("Could not stage the failed restored library for rollback.")
            }
            if (!previous.renameTo(databaseFile)) {
                if (failed.exists()) failed.renameTo(databaseFile)
                throw IllegalStateException("Could not reactivate the previous library database.")
            }
            failed.delete()
            result.success(true)
        } catch (error: Throwable) {
            if (!databaseFile.exists() && failed.exists()) failed.renameTo(databaseFile)
            result.error("BACKUP_DATABASE_ROLLBACK_FAILED", error.message, null)
        }
    }

    private fun getBackupCapabilities(result: MethodChannel.Result) {
        try {
            // Probe the same Android system SQLite engine used by SQLiteDatabase
            // without opening or mutating Resonate's live library database.
            val probe = android.database.sqlite.SQLiteDatabase.create(null)
            val version = try {
                probe.rawQuery("SELECT sqlite_version()", null).use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0) else "0.0.0"
                }
            } finally {
                probe.close()
            }
            val parts = version.split('.').mapNotNull { it.toIntOrNull() }
            val supported = parts.getOrNull(0)?.let { major ->
                major > 3 || (major == 3 && (parts.getOrNull(1) ?: 0) >= 27)
            } ?: false
            result.success(
                mapOf(
                    "sqliteVersion" to version,
                    "supportsProgressBackup" to supported,
                ),
            )
        } catch (error: Throwable) {
            result.error("BACKUP_CAPABILITY_CHECK_FAILED", error.message, null)
        }
    }

    private fun setWeeklyBackupSchedule(
        enabled: Boolean,
        treeUri: String,
        includeProgress: Boolean,
        result: MethodChannel.Result,
    ) {
        try {
            val workManager = WorkManager.getInstance(applicationContext)
            if (!enabled) {
                workManager.cancelUniqueWork(ResonateWeeklyBackupWorker.UNIQUE_WORK_NAME)
                val paused = org.json.JSONObject()
                    .put("status", "paused")
                    .put("at", System.currentTimeMillis())
                    .put("detail", "Automatic weekly backups are disabled.")
                getSharedPreferences("FlutterSharedPreferences", android.content.Context.MODE_PRIVATE)
                    .edit()
                    .putString("flutter.resonate_backup_worker_status_v1", paused.toString())
                    .commit()
                result.success(true)
                return
            }

            require(treeUri.isNotBlank()) { "Choose a backup folder before enabling weekly backups." }
            val passphrase = BackupPassphraseVault.load(applicationContext)
            require(passphrase != null && passphrase.length >= 12) {
                "Set a recovery passphrase before enabling weekly backups."
            }
            val uri = Uri.parse(treeUri)
            val access = contentResolver.persistedUriPermissions.any {
                it.uri == uri && it.isReadPermission && it.isWritePermission
            }
            require(access) { "Backup folder access is not available. Choose the folder again." }
            val prefs = getSharedPreferences("FlutterSharedPreferences", android.content.Context.MODE_PRIVATE)
            require(prefs.getString("flutter.resonate_backup_tree_uri_v1", null) == treeUri) {
                "The selected backup destination changed. Reopen Backup & Restore and try again."
            }
            require(prefs.getBoolean("flutter.resonate_backup_consent_v1", false)) {
                "Automatic backup consent is disabled."
            }
            val progressAllowed = includeProgress &&
                prefs.getBoolean("flutter.resonate_backup_progress_consent_v1", false)
            val request = PeriodicWorkRequestBuilder<ResonateWeeklyBackupWorker>(7, TimeUnit.DAYS)
                .setInputData(
                    androidx.work.Data.Builder()
                        .putString(ResonateWeeklyBackupWorker.KEY_TREE_URI, treeUri)
                        .putBoolean(ResonateWeeklyBackupWorker.KEY_INCLUDE_PROGRESS, progressAllowed)
                        .build(),
                )
                .setConstraints(
                    Constraints.Builder()
                        .setRequiresBatteryNotLow(true)
                        .build(),
                )
                .build()
            workManager.enqueueUniquePeriodicWork(
                ResonateWeeklyBackupWorker.UNIQUE_WORK_NAME,
                ExistingPeriodicWorkPolicy.UPDATE,
                request,
            )
            val scheduled = org.json.JSONObject()
                .put("status", "scheduled")
                .put("at", System.currentTimeMillis())
                .put("detail", "Encrypted weekly snapshots are scheduled. Android may defer execution while the device is idle or battery is low.")
            prefs.edit()
                .putString("flutter.resonate_backup_worker_status_v1", scheduled.toString())
                .commit()
            result.success(true)
        } catch (error: Throwable) {
            result.error("BACKUP_SCHEDULING_FAILED", error.message, null)
        }
    }

    private fun writeBackupFile(
        treeUriValue: String,
        relativePath: String,
        mimeType: String,
        bytes: ByteArray,
        result: MethodChannel.Result,
    ) {
        if (bytes.isEmpty()) {
            result.error("BACKUP_INVALID_INPUT", "Backup file content is empty.", null)
            return
        }
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        writeBackupFileAtomically(treeUriValue, relativePath, mimeType, digest, { output ->
            output.write(bytes)
            output.flush()
        }, result)
    }

    /**
     * Streams a generated SQLite snapshot from Resonate's private database
     * directory. Only the exact generated snapshot filename is accepted; the
     * method cannot be used to export arbitrary app-private files.
     */
    private fun writeBackupFileFromPath(
        treeUriValue: String,
        relativePath: String,
        mimeType: String,
        sourcePath: String,
        result: MethodChannel.Result,
    ) {
        try {
            if (sourcePath.isBlank()) {
                throw IllegalArgumentException("Backup source file is missing.")
            }
            val source = File(sourcePath).canonicalFile
            val databaseDirectory = getDatabasePath("resonate.db").parentFile?.canonicalFile
                ?: throw IllegalStateException("The private database directory is unavailable.")
            if (source.parentFile != databaseDirectory ||
                !source.name.matches(Regex("resonate_backup_snapshot_[0-9]+\\.db"))) {
                throw IllegalArgumentException("Only generated Resonate database snapshots can be streamed to backup storage.")
            }
            if (!source.isFile || source.length() <= 0L) {
                throw IllegalStateException("The generated library snapshot is missing or empty.")
            }
            val expectedDigest = source.inputStream().use { sha256(it) }
            writeBackupFileAtomically(treeUriValue, relativePath, mimeType, expectedDigest, { output ->
                source.inputStream().use { input ->
                    input.copyTo(output, 64 * 1024)
                    output.flush()
                }
            }, result)
        } catch (error: SecurityException) {
            result.error("BACKUP_ACCESS_REVOKED", error.message, null)
        } catch (error: IllegalArgumentException) {
            result.error("BACKUP_INVALID_SOURCE", error.message, null)
        } catch (error: Throwable) {
            result.error("BACKUP_WRITE_FAILED", error.message, null)
        }
    }

    /**
     * Encrypts a generated SQLite snapshot in bounded memory before atomically
     * publishing it to the user-selected backup folder.
     */
    private fun writeBackupEncryptedDatabaseFromPath(
        treeUriValue: String,
        relativePath: String,
        mimeType: String,
        sourcePath: String,
        passphrase: String,
        result: MethodChannel.Result,
    ) {
        val encryptedFile = File(cacheDir, "resonate_encrypted_backup_${System.currentTimeMillis()}.bin")
        try {
            val source = File(sourcePath).canonicalFile
            val databaseDirectory = getDatabasePath("resonate.db").parentFile?.canonicalFile
                ?: throw IllegalStateException("The private database directory is unavailable.")
            if (source.parentFile != databaseDirectory ||
                !source.name.matches(Regex("resonate_backup_snapshot_[0-9]+\\.db"))) {
                throw IllegalArgumentException("Only generated Resonate database snapshots can be encrypted.")
            }
            ResonateBackupFileCrypto.encryptFile(
                source, encryptedFile, passphrase, "Progress/resonate_library.db",
            )
            val digest = encryptedFile.inputStream().use { sha256(it) }
            writeBackupFileAtomically(treeUriValue, relativePath, mimeType, digest, { output ->
                encryptedFile.inputStream().use { input ->
                    input.copyTo(output, 64 * 1024)
                    output.flush()
                }
            }, result)
        } catch (error: Throwable) {
            result.error("BACKUP_ENCRYPT_FAILED", error.message, null)
        } finally {
            encryptedFile.delete()
        }
    }

    /**
     * Stages and verifies a backup file using streaming SHA-256 digests. Large
     * SQLite files never need to be materialized as a Dart or Kotlin byte array.
     */
    private fun writeBackupFileAtomically(
        treeUriValue: String,
        relativePath: String,
        mimeType: String,
        expectedDigest: ByteArray,
        writeContent: (OutputStream) -> Unit,
        result: MethodChannel.Result,
    ) {
        if (treeUriValue.isBlank()) {
            result.error("BACKUP_INVALID_INPUT", "Backup destination is empty.", null)
            return
        }
        val segments = relativePath.split('/').filter { it.isNotBlank() }
        if (segments.isEmpty() || segments.any { it == "." || it == ".." }) {
            result.error("BACKUP_INVALID_PATH", "Invalid backup file path.", null)
            return
        }
        try {
            val treeUri = Uri.parse(treeUriValue)
            val hasPersistedAccess = contentResolver.persistedUriPermissions.any {
                it.uri == treeUri && it.isReadPermission && it.isWritePermission
            }
            if (!hasPersistedAccess) {
                throw SecurityException("Backup folder access has been revoked. Choose the backup folder again in Settings.")
            }
            val tree = DocumentFile.fromTreeUri(
                this,
                treeUri,
            ) ?: throw SecurityException("Backup folder access is unavailable. Choose the backup folder again in Settings.")
            var directory = tree
            for (segment in segments.dropLast(1)) {
                directory = directory.findFile(segment)
                    ?: directory.createDirectory(segment)
                    ?: throw IllegalStateException("Android could not create backup folder $segment.")
                if (!directory.isDirectory) {
                    throw IllegalStateException("Backup path component $segment is not a folder.")
                }
            }

            val fileName = segments.last()
            val token = java.util.UUID.randomUUID().toString().replace("-", "")
            val temporaryName = ".$fileName.$token.pending"
            val previousName = ".$fileName.$token.previous"
            val temporary = directory.createFile(mimeType, temporaryName)
                ?: throw IllegalStateException("Android could not stage backup file $fileName.")
            var previous: DocumentFile? = null
            try {
                contentResolver.openOutputStream(temporary.uri, "wt")?.use { stream ->
                    writeContent(stream)
                    stream.flush()
                } ?: throw IllegalStateException("Android could not open the staged backup file.")

                val stagedDigest = contentResolver.openInputStream(temporary.uri)?.use {
                    sha256(it)
                } ?: throw IllegalStateException("Android could not verify the staged backup file.")
                if (!MessageDigest.isEqual(stagedDigest, expectedDigest)) {
                    throw IllegalStateException("Backup file verification failed; the previous file was preserved.")
                }

                val existing = directory.findFile(fileName)
                if (existing != null) {
                    if (!existing.isFile || !existing.renameTo(previousName)) {
                        throw IllegalStateException("Android could not safely stage the previous backup file.")
                    }
                    previous = directory.findFile(previousName)
                        ?: throw IllegalStateException("The previous backup file could not be located after staging.")
                }

                if (!temporary.renameTo(fileName)) {
                    throw IllegalStateException("Android could not atomically replace backup file $fileName.")
                }
                val published = directory.findFile(fileName)
                    ?: throw IllegalStateException("The replaced backup file could not be verified.")
                val publishedDigest = contentResolver.openInputStream(published.uri)?.use {
                    sha256(it)
                } ?: throw IllegalStateException("Android could not verify the replaced backup file.")
                if (!MessageDigest.isEqual(publishedDigest, expectedDigest)) {
                    published.delete()
                    previous?.renameTo(fileName)
                    throw IllegalStateException("The replaced backup file failed verification; the previous file was restored.")
                }
                previous?.delete()
                result.success(true)
            } catch (error: Throwable) {
                // Best-effort rollback: never delete the only known-good copy.
                val current = directory.findFile(fileName)
                val recoverablePrevious = previous ?: directory.findFile(previousName)
                if (recoverablePrevious != null) {
                    // If publication already renamed the new file into place,
                    // discard that unverified replacement before restoring the
                    // previous known-good document.
                    current?.delete()
                    recoverablePrevious.renameTo(fileName)
                }
                directory.findFile(temporaryName)?.delete()
                throw error
            }
        } catch (error: SecurityException) {
            result.error(
                "BACKUP_ACCESS_REVOKED",
                error.message ?: "Backup folder access was revoked. Choose the backup folder again in Settings.",
                null,
            )
        } catch (error: Throwable) {
            result.error("BACKUP_WRITE_FAILED", error.message, null)
        }
    }

    private fun sha256(input: InputStream): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (count > 0) digest.update(buffer, 0, count)
        }
        return digest.digest()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == diagnosticFileRequestCode) {
            val result = diagnosticFileResult
            diagnosticFileResult = null
            val bytes = pendingDiagnosticBytes
            pendingDiagnosticBytes = null
            if (result == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null || bytes == null) { result.success(null); return }
            try {
                contentResolver.openOutputStream(data.data!!)?.use { it.write(bytes); it.flush() }
                    ?: throw IllegalStateException("Could not open selected document.")
                result.success(data.data!!.toString())
            } catch (e: Exception) { result.error("SAVE_FAILED", e.message, null) }
            return
        }
        if (requestCode == backupFolderRequestCode) {
            val result = backupFolderResult
            backupFolderResult = null
            if (result == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(null)
                return
            }
            val uri = data.data!!
            val requested = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            val grantFlags = data.flags and requested
            if (grantFlags and requested != requested) {
                result.error(
                    "BACKUP_FOLDER_PERMISSION_MISSING",
                    "Android must grant read and write access to the selected folder. Please choose it again.",
                    null,
                )
                return
            }
            try {
                contentResolver.takePersistableUriPermission(uri, grantFlags)
                val persisted = contentResolver.persistedUriPermissions.any {
                    it.uri == uri && it.isReadPermission && it.isWritePermission
                }
                if (!persisted) throw IllegalStateException("Folder access was not retained.")
                val documentId = DocumentsContract.getTreeDocumentId(uri)
                val name = documentId.substringAfter(':').trim('/').substringAfterLast('/').ifBlank { "Documents" }
                result.success(mapOf("uri" to uri.toString(), "name" to name))
            } catch (error: Throwable) {
                result.error("BACKUP_FOLDER_PERMISSION_FAILED", error.message, null)
            }
            return
        }
        if (requestCode != folderRequestCode) return
        val result = folderResult ?: return; folderResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) { result.success(null); return }
        val uri = data.data!!
        val grantFlags = data.flags and
            (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        if (grantFlags and Intent.FLAG_GRANT_READ_URI_PERMISSION == 0) {
            result.error(
                "FOLDER_READ_PERMISSION_MISSING",
                "Android did not grant read access to the selected folder. Please choose it again.",
                null,
            )
            return
        }
        try {
            contentResolver.takePersistableUriPermission(uri, grantFlags)
        } catch (e: Exception) {
            android.util.Log.w("ResonateModes", "Could not persist selected folder access", e)
            result.error(
                "FOLDER_PERMISSION_PERSIST_FAILED",
                "Could not keep access to the selected folder. Please choose it again. ${e.message ?: ""}".trim(),
                null,
            )
            return
        }
        val hasReadGrant = contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isReadPermission
        }
        if (!hasReadGrant) {
            result.error(
                "FOLDER_PERMISSION_NOT_PERSISTED",
                "Android did not retain access to the selected folder. Please choose it again.",
                null,
            )
            return
        }
        val documentId = DocumentsContract.getTreeDocumentId(uri)
        val name = documentId.substringAfter(':').trim('/').substringAfterLast('/').ifBlank { "Device storage" }
        result.success(mapOf("uri" to uri.toString(), "name" to name))
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        permissionHelper.onRequestPermissionsResult(requestCode, grantResults)
    }

    private fun failPendingActivityResults() {
        folderResult?.error("ACTIVITY_DESTROYED", "The folder picker was interrupted because Resonate closed.", null)
        diagnosticFileResult?.error("ACTIVITY_DESTROYED", "The document picker was interrupted because Resonate closed.", null)
        backupFolderResult?.error("ACTIVITY_DESTROYED", "The backup folder picker was interrupted because Resonate closed.", null)
        folderResult = null
        diagnosticFileResult = null
        backupFolderResult = null
        pendingDiagnosticBytes = null
    }

    override fun onDestroy() {
        backupIoExecutor.shutdown()
        // Drain accepted lyrics lookups; a retained FlutterEngine still owns
        // their MethodChannel results during configuration recreation.
        lyricsIoExecutor.shutdown()
        // FlutterActivity retains its FlutterEngine during configuration
        // changes. The Media3 bridge is bound to that engine's messenger, so
        // keep it alive when only this Activity instance is being recreated.
        // Its application context avoids retaining the outgoing Activity.
        if (!isChangingConfigurations) {
            media3PlaybackBridge?.release()
            media3PlaybackBridge = null
        }
        val preservePendingResults = isChangingConfigurations
        if (!preservePendingResults) {
            effectsChannelHandler.release()
            failPendingActivityResults()
            permissionHelper.failPendingRequests()
        }
        pcmAnalysisHandler.release(preservePendingResults = preservePendingResults)
        folderScanHandler.release(preservePendingResults = preservePendingResults)
        if (preservePendingResults) {
            // These executors service method-channel calls on the retained
            // FlutterEngine. Drain accepted work so its Result callbacks are
            // not lost when the outgoing Activity is recreated.
            psychicAnalysisExecutor.shutdown()
            psychicCalibrationExecutor.shutdown()
        } else {
            psychicAnalysisExecutor.shutdownNow()
            psychicCalibrationExecutor.shutdownNow()
        }
        super.onDestroy()
    }
}
