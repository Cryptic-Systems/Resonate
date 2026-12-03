package com.Aetherion.Resonate

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import androidx.documentfile.provider.DocumentFile
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.TimeUnit

/**
 * Builds a fresh encrypted recovery snapshot from durable app state.
 *
 * This worker deliberately mirrors the portable schema written by the
 * foreground Dart service. It never copies an older snapshot: settings and,
 * when separately consented, a consistent SQLite VACUUM INTO image are read
 * from the current installation for every run.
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
        private const val PREFS_NAME = "FlutterSharedPreferences"
        private const val BACKUP_CONSENT = "flutter.resonate_backup_consent_v1"
        private const val PROGRESS_CONSENT = "flutter.resonate_backup_progress_consent_v1"
        private const val CONSENT_REVISION = "flutter.resonate_backup_consent_revision_v1"
        private const val PROGRESS_CONSENT_REVISION = "flutter.resonate_backup_progress_consent_revision_v1"
        private const val LAST_BACKUP = "flutter.resonate_backup_last_success_v1"
        private const val SCHEMA_VERSION = 1
        private const val KEEP_COUNT = 30

        private val portablePreferenceKeys = listOf(
            // Reviewed user preferences only; permissions and device URIs stay local.
            "dj_mode_enabled",
            "crossfade_enabled",
            "library_restricted_song_ids",
            "library_sort_by",
            "library_filter_by",
            "library_auto_scan",
            "library_min_duration_ms",
            "isDarkMode",
            "useSystemTheme",
            "pureBlack",
            "dj_mode_beat_align",
            "dj_mode_tempo_match",
            "dj_mode_harmonic_mix",
            "dj_mode_max_stretch_percent",
            "dj_mode_analyze_idle",
            "dj_mode_transition_sfx",
            "dj_mode_aggressiveness",
            "dj_mode_min_confidence",
            "crossfade_duration",
            "crossfade_fade_type",
            "audio_focus_automation_enabled",
            "audio_focus_automation_level",
            "audio_focus_pause_resume_fade_enabled",
            "audio_leveling_enabled_v1",
            "audio_leveling_target_rms_dbfs_v1",
            "resonate_voice_feedback_enabled",
            "playback_speed",
            "playback_pitch",
            "normalization_enabled",
            "target_loudness",
            "audio_viz_enabled",
            "audio_viz_type",
            "audio_viz_sensitivity",
            "audio_viz_smoothing",
            "audio_viz_waveform",
            "audio_viz_particles",
            "audio_viz_mirror",
            "audio_viz_bass",
            "audio_viz_orb_reactive",
            "audio_viz_smooth",
            "audio_viz_fps",
            "ask_resonate_selected_shape_v1",
        )
        private val progressPreferenceKeys = listOf(
            "intelligence_listening_patterns_v1",
            "intelligence_pattern_learned_events_v1",
            "intelligence_listening_states_v1",
            "companion_decision_log_v1",
            "eq_lean_song_v1",
            "eq_lean_artist_v1",
            "resonate_dj_hot_cues_v2",
            "resonate_dj_cue_points_v1",
            "dj_transition_memory_v2",
            "dj_transition_memory_v1",
            "dj_transition_pair_presets_v1",
            "intelligence_feedback",
            "intelligence_avoided_artists",
            "intelligence_generated_mix_memory_v1",
            "intelligence_long_mix_memory_v1",
            "intelligence_seek_memory_v1",
            "playback_queue_song_ids",
            "playback_queue_index",
            "last_queue_song_ids",
            "last_queue_index",
            "last_queue_saved_at",
        )
    }

    private val resolver get() = applicationContext.contentResolver
    private val prefs get() = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    override fun doWork(): Result {
        return try {
            recordStatus("running", "Creating a fresh encrypted recovery snapshot.")
            val treeUri = inputData.getString(KEY_TREE_URI)?.takeIf { it.isNotBlank() }
                ?: prefs.getString("flutter.resonate_backup_tree_uri_v1", null)
                ?: throw IllegalStateException("The selected backup folder is unavailable.")
            require(prefs.getString("flutter.resonate_backup_tree_uri_v1", null) == treeUri) {
                "The backup destination changed; the outdated weekly request has been rejected."
            }
            require(prefs.getBoolean(BACKUP_CONSENT, false)) {
                "Automatic backup consent is disabled."
            }
            val includeProgress = inputData.getBoolean(KEY_INCLUDE_PROGRESS, false) &&
                prefs.getBoolean(PROGRESS_CONSENT, false)
            val passphrase = BackupPassphraseVault.load(applicationContext)
                ?: throw IllegalStateException("Set the recovery passphrase before automatic backups.")

            // Foreground weekly checks and change-triggered backups share the
            // same last-success timestamp. Avoid creating a duplicate weekly
            // snapshot if the app already produced a fresh recovery point.
            val lastBackupRaw = prefs.getString(LAST_BACKUP, null)
            val lastBackupDate = lastBackupRaw?.let { raw ->
                runCatching {
                    SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
                        timeZone = TimeZone.getTimeZone("UTC")
                    }.parse(raw)
                }.getOrNull()
            }
            if (lastBackupDate != null && System.currentTimeMillis() - lastBackupDate.time < TimeUnit.DAYS.toMillis(7)) {
                recordStatus("success", "Skipped: a verified recovery snapshot was already created within the last seven days.")
                return Result.success()
            }

            val treeUriParsed = Uri.parse(treeUri)
            val hasAccess = resolver.persistedUriPermissions.any {
                it.uri == treeUriParsed && it.isReadPermission && it.isWritePermission
            }
            if (!hasAccess) throw SecurityException("Backup folder access was revoked. Choose the folder again.")

            createSnapshot(treeUriParsed, passphrase, includeProgress)
            recordStatus("success", "The latest encrypted recovery snapshot was verified and saved.")
            Result.success()
        } catch (error: Throwable) {
            recordStatus("failed", error.message ?: "Automatic backup failed.")
            if (error is IOException) Result.retry() else Result.failure()
        }
    }

    private fun createSnapshot(treeUri: Uri, passphrase: String, includeProgress: Boolean) {
        val consentRevision = prefs.getString(CONSENT_REVISION, "0") ?: "0"
        val progressConsentRevision = prefs.getString(PROGRESS_CONSENT_REVISION, "0") ?: "0"
        val now = Date()
        val iso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }.format(now)
        val stamp = iso.replace(':', '-').replace('.', '-') + "_${now.time}"
        val snapshotName = "resonate_backup_$stamp"
        val pendingName = ".$snapshotName.pending"
        val root = DocumentFile.fromTreeUri(applicationContext, treeUri)
            ?: throw SecurityException("Backup folder is unavailable.")
        val backups = root.findFile("Backups") ?: root.createDirectory("Backups")
            ?: throw IOException("Could not create the Backups folder.")
        if (!backups.isDirectory) throw IOException("The Backups location is not a folder.")
        if (backups.findFile(snapshotName) != null) throw IOException("A backup with this name already exists.")
        backups.findFile(pendingName)?.delete()
        val pending = backups.createDirectory(pendingName)
            ?: throw IOException("Could not stage the new recovery snapshot.")

        var published = false
        val databaseSnapshot = File(applicationContext.cacheDir, "resonate_weekly_db_${now.time}.db")
        val encryptedDatabase = File(applicationContext.cacheDir, "resonate_weekly_db_${now.time}.enc")
        try {
            val general = JSONObject()
            for (key in portablePreferenceKeys) {
                val value = prefs.all["flutter.$key"] ?: continue
                general.put(key, portableValue(value))
            }
            val generalDocument = JSONObject()
                .put("format", "resonate_general_settings")
                .put("version", 1)
                .put("exportedAt", iso)
                .put("settings", general)

            val dspRaw = prefs.getString("flutter.resonate_dsp_settings_v1", null)
                ?: throw IllegalStateException("DSP settings have not been initialized; open Resonate before the first automatic backup.")
            val dsp = JSONObject(dspRaw)
            require(dsp.optInt("version") in 1..7) { "The saved DSP settings format is unsupported." }
            val equalizer = JSONObject()
                .put("format", "resonate_equalizer_backup")
                .put("version", 1)
                .put("exportedAt", iso)
                .put("dsp", dsp)
                .put("customPresets", decodeArray(prefs.getString("flutter.equalizer_custom_presets_v1", null)))
                .put("customSoundProfiles", decodeArray(prefs.getString("flutter.resonate_custom_sound_profiles_v1", null)))

            val intelligenceSettings = JSONObject()
                .put("exploration", prefInt("intelligence_exploration", 35))
                .put("confidenceThreshold", prefDouble("intelligence_confidence_threshold", 0.65))
                .put("automaticQueue", prefs.getBoolean("flutter.intelligence_automatic_queue", true))
                .put("artistRepeat", prefs.getBoolean("flutter.intelligence_artist_repeat", false))
                .put("sessionIntelligence", prefs.getBoolean("flutter.intelligence_session_enabled", true))
                .put("explanations", prefs.getBoolean("flutter.intelligence_explanations", true))
                .put("learnedEq", prefs.getBoolean("flutter.intelligence_learned_eq", false))
                .put("autopilotCrossfade", prefs.getBoolean("flutter.intelligence_autopilot_crossfade", true))
                .put("autopilotCrossfadeMs", prefInt("intelligence_autopilot_crossfade_ms", 5000))
                .put("autopilotConsent", prefs.getBoolean("flutter.intelligence_autopilot_consent", false))
                .put("intelligenceEnabled", prefs.getBoolean("flutter.intelligence_enabled", true))
                .put("autonomy", prefInt("intelligence_autonomy", 1))
                .put("autopilotGraduated", prefs.getBoolean("flutter.intelligence_autopilot_graduated", false))
            val intelligence = JSONObject()
                .put("format", "resonate_intelligence_settings")
                .put("version", 1)
                .put("exportedAt", iso)
                .put("settings", intelligenceSettings)
                .put("mix", JSONObject()
                    .put("targetMinutes", prefInt("intelligence_mix_target_minutes", 60))
                    .put("longFormEnabled", prefs.getBoolean("flutter.intelligence_mix_long_form_enabled", true))
                    .put("minimumLongFormMinutes", prefInt("intelligence_mix_long_form_minimum_minutes", 20))
                    .put("replaySensitivity", prefInt("intelligence_mix_replay_sensitivity", 2))
                    .put("autoEvolutionEnabled", prefs.getBoolean("flutter.intelligence_mix_auto_evolution_enabled", true)))

            writeEncryptedJson(pending, "Settings/general_settings.json", generalDocument, passphrase)
            writeEncryptedJson(pending, "Equalizer/equalizer.json", equalizer, passphrase)
            writeEncryptedJson(pending, "Intelligence/intelligence_settings.json", intelligence, passphrase)

            val manifest = JSONObject()
                .put("format", "resonate_recovery_backup")
                .put("encryption", "AES-256-GCM")
                .put("schemaVersion", SCHEMA_VERSION)
                .put("createdAt", iso)
                .put("reason", "weekly")
                .put("progressBackupStatus", if (includeProgress) "complete" else "not_requested")
                .put("sqliteVersion", if (includeProgress) createDatabaseSnapshot(databaseSnapshot) else "not_checked")
                .put("appVersion", "${BuildConfig.VERSION_NAME}+${BuildConfig.VERSION_CODE}")
                .put("consentRevision", consentRevision)
                .put("progressConsentRevision", progressConsentRevision)
                .put("includesProgress", includeProgress)
                .put("includes", JSONObject()
                    .put("generalSettings", true)
                    .put("equalizerAndDsp", true)
                    .put("intelligenceSettings", true)
                    .put("analysisProgressAndListeningHistory", includeProgress)
                    .put("savedQueueAndMixHistory", includeProgress)
                    .put("learnedDjAndEqualizerState", includeProgress)
                    .put("intelligenceLearningMemory", includeProgress))
                .put("restoreNote", "Music files are not included. Track analysis reconnects when the original files are available again.")

            if (includeProgress) {
                ResonateBackupFileCrypto.encryptFile(
                    databaseSnapshot, encryptedDatabase, passphrase, "Progress/resonate_library.db",
                )
                writeFileAtomically(
                    ensureDirectory(pending, "Progress"),
                    "resonate_library.db",
                    "application/vnd.sqlite3",
                    encryptedDatabase,
                )
                val memory = JSONObject()
                for (key in progressPreferenceKeys) {
                    val value = prefs.all["flutter.$key"] ?: continue
                    memory.put(key, portableValue(value))
                }
                val memoryDocument = JSONObject()
                    .put("format", "resonate_intelligence_memory")
                    .put("version", 1)
                    .put("exportedAt", iso)
                    .put("memory", memory)
                writeEncryptedJson(pending, "Progress/intelligence_memory.json", memoryDocument, passphrase)
                writeEncryptedJson(pending, "Intelligence/intelligence_memory.json", memoryDocument, passphrase)
            }

            writeJsonAtomically(pending, "manifest.json", manifest)
            val auth = ResonateBackupFileCrypto.encryptJsonPayload(
                manifest.toString().toByteArray(Charsets.UTF_8), passphrase, "manifest.auth.json",
            )
            writeJsonAtomically(pending, "manifest.auth.json", auth)

            // Consent can be revoked while SQLite is being copied or the
            // encrypted payloads are being written. Recheck immediately before
            // promotion so a stale worker cannot publish after revocation.
            require(prefs.getBoolean(BACKUP_CONSENT, false)) {
                "Automatic backup consent was revoked before publication."
            }
            require(prefs.getString(CONSENT_REVISION, "0") == consentRevision) {
                "Automatic backup consent changed while this snapshot was being created."
            }
            if (includeProgress) {
                require(prefs.getBoolean(PROGRESS_CONSENT, false)) {
                    "Progress backup consent was revoked before publication."
                }
                require(prefs.getString(PROGRESS_CONSENT_REVISION, "0") == progressConsentRevision) {
                    "Progress backup consent changed while this snapshot was being created."
                }
            }
            require(prefs.getString("flutter.resonate_backup_tree_uri_v1", null) == treeUri.toString()) {
                "The backup destination changed before publication."
            }
            require(BackupPassphraseVault.load(applicationContext) == passphrase) {
                "The recovery passphrase changed before publication."
            }
            validateSnapshot(pending, manifest, passphrase)
            if (!pending.renameTo(snapshotName)) {
                throw IOException("Android could not publish the completed recovery snapshot.")
            }
            published = true
            prefs.edit().putString(LAST_BACKUP, iso).commit()
            pruneSnapshots(backups)
        } finally {
            databaseSnapshot.delete()
            encryptedDatabase.delete()
            if (!published) pending.delete()
        }
    }

    /** Returns the SQLite engine version used for the consistent snapshot. */
    private fun createDatabaseSnapshot(destination: File): String {
        val live = applicationContext.getDatabasePath("resonate.db")
        if (!live.isFile || live.length() <= 0L) {
            throw IllegalStateException("The library database is unavailable for progress backup.")
        }
        destination.delete()
        val db = SQLiteDatabase.openDatabase(live.absolutePath, null, SQLiteDatabase.OPEN_READWRITE)
        try {
            val version = db.rawQuery("SELECT sqlite_version()", null).use {
                if (!it.moveToFirst()) throw IllegalStateException("Could not determine SQLite version.")
                it.getString(0)
            }
            val parts = version.split('.').map { it.toIntOrNull() ?: 0 }
            val supported = parts.getOrElse(0) { 0 } > 3 ||
                (parts.getOrElse(0) { 0 } == 3 && parts.getOrElse(1) { 0 } >= 27)
            if (!supported) throw IllegalStateException("SQLite $version cannot create a consistent progress snapshot.")
            val escaped = destination.absolutePath.replace("'", "''")
            db.execSQL("VACUUM INTO '$escaped'")
            if (!destination.isFile || destination.length() <= 0L) {
                throw IOException("SQLite did not create a complete progress snapshot.")
            }
            val check = SQLiteDatabase.openDatabase(destination.absolutePath, null, SQLiteDatabase.OPEN_READONLY)
            try {
                check.rawQuery("PRAGMA integrity_check", null).use { cursor ->
                    if (!cursor.moveToFirst() || cursor.getString(0) != "ok") {
                        throw IllegalStateException("The generated progress snapshot failed integrity validation.")
                    }
                }
            } finally {
                check.close()
            }
            return version
        } finally {
            db.close()
        }
    }

    private fun validateSnapshot(snapshot: DocumentFile, manifest: JSONObject, passphrase: String) {
        fun decrypt(folder: String, name: String): JSONObject {
            val file = snapshot.findFile(folder)?.findFile(name)
                ?: throw IllegalStateException("Required backup payload $folder/$name is missing.")
            val envelope = readJson(file)
            val plain = ResonateBackupFileCrypto.decryptJsonPayload(envelope, passphrase, "$folder/$name")
            return JSONObject(String(plain, Charsets.UTF_8))
        }
        val general = decrypt("Settings", "general_settings.json")
        require(general.optString("format") == "resonate_general_settings" &&
            general.optInt("version") == 1 && general.optJSONObject("settings") != null)
        val equalizer = decrypt("Equalizer", "equalizer.json")
        require(equalizer.optString("format") in setOf("resonate_equalizer_backup", "resonate_equalizer_settings") &&
            equalizer.optInt("version") == 1 && equalizer.optJSONObject("dsp") != null)
        val intelligence = decrypt("Intelligence", "intelligence_settings.json")
        require(intelligence.optString("format") == "resonate_intelligence_settings" &&
            intelligence.optInt("version") == 1 && intelligence.optJSONObject("settings") != null)
        val authFile = snapshot.findFile("manifest.auth.json") ?: throw IllegalStateException("Authenticated manifest is missing.")
        val plainManifestFile = snapshot.findFile("manifest.json")
            ?: throw IllegalStateException("Backup manifest is missing.")
        val storedManifest = readJson(plainManifestFile)
        val authenticated = ResonateBackupFileCrypto.decryptJsonPayload(readJson(authFile), passphrase, "manifest.auth.json")
        val authenticatedManifest = JSONObject(String(authenticated, Charsets.UTF_8))
        require(jsonValuesEqual(authenticatedManifest, storedManifest) &&
            jsonValuesEqual(storedManifest, manifest)) {
            "The backup manifest authentication check failed."
        }
        if (manifest.optBoolean("includesProgress")) {
            val memory = decrypt("Progress", "intelligence_memory.json")
            require(memory.optString("format") == "resonate_intelligence_memory" &&
                memory.optInt("version") == 1 && memory.optJSONObject("memory") != null)
            val encrypted = snapshot.findFile("Progress")?.findFile("resonate_library.db")
                ?: throw IllegalStateException("Progress database is missing.")
            val staged = File(applicationContext.cacheDir, "resonate_weekly_validate_${System.currentTimeMillis()}.db")
            val source = File(applicationContext.cacheDir, "resonate_weekly_validate_${System.currentTimeMillis()}.enc")
            try {
                resolver.openInputStream(encrypted.uri)?.use { input ->
                    source.outputStream().use { output -> input.copyTo(output, 64 * 1024); output.fd.sync() }
                } ?: throw IOException("Could not read the encrypted progress database.")
                ResonateBackupFileCrypto.decryptFile(source, staged, passphrase, "Progress/resonate_library.db")
                val db = SQLiteDatabase.openDatabase(staged.absolutePath, null, SQLiteDatabase.OPEN_READONLY)
                try {
                    db.rawQuery("PRAGMA integrity_check", null).use {
                        require(it.moveToFirst() && it.getString(0) == "ok") {
                            "The encrypted progress database failed integrity validation."
                        }
                    }
                } finally {
                    db.close()
                }
            } finally {
                staged.delete()
                source.delete()
            }
        }
    }

    private fun writeEncryptedJson(parent: DocumentFile, relativePath: String, value: JSONObject, passphrase: String) {
        val envelope = ResonateBackupFileCrypto.encryptJsonPayload(
            value.toString().toByteArray(Charsets.UTF_8),
            passphrase,
            relativePath,
        )
        writeJsonAtomically(parent, relativePath, envelope)
    }

    private fun writeJsonAtomically(parent: DocumentFile, relativePath: String, value: JSONObject) {
        val segments = relativePath.split('/').filter { it.isNotBlank() }
        require(segments.isNotEmpty() && segments.none { it == "." || it == ".." }) {
            "Invalid backup JSON path."
        }
        val directory = if (segments.size == 1) parent else ensureDirectory(parent, segments.dropLast(1).joinToString("/"))
        writeBytesAtomically(
            directory,
            segments.last(),
            "application/json",
            value.toString().toByteArray(Charsets.UTF_8),
        )
    }

    /** Stream large database ciphertext without ever materializing it in a ByteArray. */
    private fun writeFileAtomically(parent: DocumentFile, name: String, mimeType: String, source: File) {
        require(source.isFile && source.length() > 0L) { "Encrypted database snapshot is missing or empty." }
        val tempName = ".$name.${java.util.UUID.randomUUID()}.pending"
        val temp = parent.createFile(mimeType, tempName) ?: throw IOException("Could not stage backup file $name.")
        try {
            val expected = source.inputStream().use { sha256(it) }
            resolver.openOutputStream(temp.uri, "wt")?.use { output ->
                source.inputStream().use { input -> input.copyTo(output, 64 * 1024) }
                output.flush()
            } ?: throw IOException("Could not write backup file $name.")
            val staged = resolver.openInputStream(temp.uri)?.use { sha256(it) }
                ?: throw IOException("Could not verify backup file $name.")
            require(MessageDigest.isEqual(expected, staged)) { "Backup file $name failed its write verification." }
            if (!temp.renameTo(name)) throw IOException("Could not publish backup file $name.")
        } catch (error: Throwable) {
            temp.delete()
            throw error
        }
    }

    private fun writeBytesAtomically(parent: DocumentFile, name: String, mimeType: String, bytes: ByteArray) {
        val tempName = ".$name.${java.util.UUID.randomUUID()}.pending"
        val temp = parent.createFile(mimeType, tempName) ?: throw IOException("Could not stage backup file $name.")
        try {
            resolver.openOutputStream(temp.uri, "wt")?.use { it.write(bytes); it.flush() }
                ?: throw IOException("Could not write backup file $name.")
            val stagedDigest = resolver.openInputStream(temp.uri)?.use { sha256(it) }
                ?: throw IOException("Could not verify backup file $name.")
            require(MessageDigest.isEqual(stagedDigest, MessageDigest.getInstance("SHA-256").digest(bytes))) {
                "Backup file $name failed its write verification."
            }
            if (!temp.renameTo(name)) throw IOException("Could not publish backup file $name.")
        } catch (error: Throwable) {
            temp.delete()
            throw error
        }
    }

    private fun ensureDirectory(root: DocumentFile, path: String): DocumentFile {
        var current = root
        for (segment in path.split('/')) {
            current = current.findFile(segment) ?: current.createDirectory(segment)
                ?: throw IOException("Could not create backup folder $segment.")
            if (!current.isDirectory) throw IOException("Backup path $segment is not a folder.")
        }
        return current
    }

    private fun readJson(file: DocumentFile): JSONObject {
        val text = resolver.openInputStream(file.uri)?.bufferedReader()?.use { it.readText() }
            ?: throw IOException("Could not read backup JSON.")
        return JSONObject(text)
    }

    private fun prefInt(key: String, fallback: Int): Int {
        val raw = prefs.all["flutter.$key"]
        return when (raw) {
            is Number -> raw.toInt()
            is String -> raw.toIntOrNull() ?: fallback
            else -> fallback
        }
    }

    private fun prefDouble(key: String, fallback: Double): Double {
        val raw = prefs.all["flutter.$key"]
        val value = when (raw) {
            is Number -> raw.toDouble()
            is String -> raw.toDoubleOrNull()
            else -> null
        }
        return value?.takeIf { it.isFinite() } ?: fallback
    }

    private fun decodeArray(raw: String?): JSONArray {
        if (raw.isNullOrBlank()) return JSONArray()
        return try { JSONArray(raw) } catch (_: Throwable) { JSONArray() }
    }

    private fun portableValue(value: Any): Any = when (value) {
        is Set<*> -> JSONArray(value.filterIsInstance<String>().sorted())
        else -> value
    }

    private fun sha256(input: java.io.InputStream): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (count > 0) digest.update(buffer, 0, count)
        }
        return digest.digest()
    }

    private fun jsonValuesEqual(left: Any?, right: Any?): Boolean {
        if (left is JSONObject && right is JSONObject) {
            val leftKeys = left.keys().asSequence().toSet()
            val rightKeys = right.keys().asSequence().toSet()
            return leftKeys == rightKeys && leftKeys.all { jsonValuesEqual(left.opt(it), right.opt(it)) }
        }
        if (left is JSONArray && right is JSONArray) {
            if (left.length() != right.length()) return false
            return (0 until left.length()).all { jsonValuesEqual(left.opt(it), right.opt(it)) }
        }
        return left == right || (left != null && right != null && left.toString() == right.toString())
    }

    private fun pruneSnapshots(backups: DocumentFile) {
        val snapshots = backups.listFiles()
            .filter { it.isDirectory && isCompleteEncryptedSnapshot(it) }
            .sortedByDescending { it.lastModified() }
        snapshots.drop(KEEP_COUNT).forEach { it.delete() }
    }

    private fun isCompleteEncryptedSnapshot(snapshot: DocumentFile): Boolean = try {
        val manifestFile = snapshot.findFile("manifest.json") ?: return false
        val manifest = readJson(manifestFile)
        manifest.optString("format") == "resonate_recovery_backup" &&
            manifest.optInt("schemaVersion") == SCHEMA_VERSION &&
            manifest.optString("encryption") == "AES-256-GCM" &&
            snapshot.findFile("manifest.auth.json")?.isFile == true &&
            snapshot.findFile("Settings")?.findFile("general_settings.json")?.isFile == true &&
            snapshot.findFile("Equalizer")?.findFile("equalizer.json")?.isFile == true &&
            snapshot.findFile("Intelligence")?.findFile("intelligence_settings.json")?.isFile == true &&
            (!manifest.optBoolean("includesProgress") ||
                (snapshot.findFile("Progress")?.findFile("resonate_library.db")?.isFile == true &&
                    snapshot.findFile("Progress")?.findFile("intelligence_memory.json")?.isFile == true))
    } catch (_: Throwable) {
        false
    }

    private fun recordStatus(status: String, detail: String) {
        val value = JSONObject()
            .put("status", status)
            .put("at", System.currentTimeMillis())
            .put("detail", detail)
        prefs.edit().putString(STATUS_KEY, value.toString()).commit()
    }
}
