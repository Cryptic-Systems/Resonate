import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/dsp_settings.dart';
import '../models/resonate_sound_profile.dart';
import 'database_helper.dart';
import 'resonate_backup_crypto.dart';
import 'backup_change_tracker.dart';
import 'intelligence_mix_settings_store.dart';
import 'intelligence_settings_store.dart';
import 'task_notification_service.dart';

/// Performs JSON encoding and the expensive PBKDF2/AES-GCM operation away
/// from Flutter's UI isolate so backup work cannot stall playback controls.
Future<Uint8List> _encryptBackupPayloadInBackground(
  Map<String, Object?> input,
) async {
  final document = input['document'] as Map<String, dynamic>;
  final passphrase = input['passphrase'] as String;
  final context = input['context'] as String;
  final plaintext = utf8.encode(const JsonEncoder.withIndent('  ').convert(document));
  final envelope = await ResonateBackupCrypto.encrypt(
    plaintext,
    passphrase: passphrase,
    context: context,
  );
  return Uint8List.fromList(
    utf8.encode(const JsonEncoder.withIndent('  ').convert(envelope)),
  );
}

Future<Map<String, dynamic>> _decryptBackupPayloadInBackground(
  Map<String, Object?> input,
) async {
  final envelope = (input['envelope'] as Map).map(
    (key, value) => MapEntry(key.toString(), value),
  );
  final plaintext = await ResonateBackupCrypto.decrypt(
    envelope,
    passphrase: input['passphrase'] as String,
    context: input['context'] as String,
  );
  final decoded = jsonDecode(utf8.decode(plaintext));
  if (decoded is! Map) {
    throw const FormatException('Decrypted backup payload must be a JSON object.');
  }
  return decoded.map((key, value) => MapEntry(key.toString(), value));
}

/// Local-first recovery snapshots written to a user-selected Documents folder.
///
/// The selected folder is granted through Android's Storage Access Framework,
/// so files remain outside app-private storage and survive app removal.

String? _safeString(SharedPreferences prefs, String key) {
  final value = prefs.get(key);
  return value is String ? value : null;
}

bool? _safeBool(SharedPreferences prefs, String key) {
  final value = prefs.get(key);
  return value is bool ? value : null;
}

/// Indicates that the new database/settings are committed but a post-commit
/// finalization step needs the startup recovery journal to finish its work.
class RestoreCommittedException implements Exception {
  const RestoreCommittedException(this.cause);

  final Object cause;

  @override
  String toString() => 'Restore data is committed; finalization needs recovery: $cause';
}

class ResonateBackupService {
  ResonateBackupService._();

  static const _channel = MethodChannel('com.aetherion.resonate/media_store');
  static const consentKey = 'resonate_backup_consent_v1';
  static const progressConsentKey = 'resonate_backup_progress_consent_v1';
  static const folderKey = 'resonate_backup_tree_uri_v1';
  static const lastBackupKey = 'resonate_backup_last_success_v1';
  static const lastChangeKey = 'resonate_backup_last_change_v1';
  static const _consentRevisionKey = 'resonate_backup_consent_revision_v1';
  static const _progressConsentRevisionKey = 'resonate_backup_progress_consent_revision_v1';
  static const _restoreJournalKey = 'resonate_restore_journal_v1';
  static const schemaVersion = 1;
  // These are user progress/learning artifacts, not portable configuration.
  // They are exported only when the separate progress consent is enabled.
  static const Set<String> _progressPreferenceKeys = {
    'intelligence_listening_patterns_v1',
    'intelligence_pattern_learned_events_v1',
    'intelligence_listening_states_v1',
    'companion_decision_log_v1',
    'eq_lean_song_v1',
    'eq_lean_artist_v1',
    'resonate_dj_hot_cues_v2',
    'resonate_dj_cue_points_v1',
    'dj_transition_memory_v2',
    'dj_transition_memory_v1',
    'dj_transition_pair_presets_v1',
    'intelligence_feedback',
    'intelligence_avoided_artists',
    'intelligence_generated_mix_memory_v1',
    'intelligence_long_mix_memory_v1',
    'intelligence_seek_memory_v1',
    // Current QueueStore keys; the older last_queue_* names are retained for
    // schema-1 backups created before queue persistence was consolidated.
    'playback_queue_song_ids',
    'playback_queue_index',
    // Current-track and per-song resume positions are part of restored progress.
    'playback_resume_position_ms',
    'playback_resume_song_id',
    'playback_resume_map_v1',
    // Retain the previous queue snapshot keys for older schema-1 backups.
    'last_queue_song_ids',
    'last_queue_index',
    'last_queue_saved_at',
  };
  static Timer? _changeDebounce;
  static bool _pendingSettingsChange = false;
  static bool _pendingProgressChange = false;
  static Future<void> _writeQueue = Future<void>.value();
  static bool _restoreInProgress = false;
  // In-memory discovery cache keeps the backup screen responsive when it is
  // reopened. The SAF directory is refreshed separately and never blocks
  // the initial screen render.
  static List<Map<String, dynamic>>? _snapshotCache;

  static List<Map<String, dynamic>> get cachedSnapshots =>
      _snapshotCache == null
          ? const []
          : _snapshotCache!
              .map((item) => Map<String, dynamic>.from(item))
              .toList(growable: false);

  /// The recovery passphrase is encrypted at rest by Android Keystore and
  /// is never stored in SharedPreferences or copied into portable backups.
  static Future<void> setRecoveryPassphrase(
    String passphrase, {
    bool createInitialBackup = true,
  }) async {
    if (passphrase.trim().length < 12) {
      throw ArgumentError('Use a recovery passphrase of at least 12 characters.');
    }
    final operation = _writeQueue.catchError((_) {}).then((_) async {
      final saved = await _channel.invokeMethod<bool>('setBackupPassphrase', {
        'passphrase': passphrase,
      });
      if (saved != true) {
        throw StateError('Android could not protect the recovery passphrase.');
      }
      final prefs = await SharedPreferences.getInstance();
      if (_safeBool(prefs, consentKey) == true) {
        final treeUri = _safeString(prefs, folderKey) ?? '';
        if (treeUri.isNotEmpty) {
          await _scheduleWeeklyBackup(
            true,
            treeUri,
            _safeBool(prefs, progressConsentKey) == true,
          );
        }
      }
    });
    _writeQueue = operation;
    await operation;

    // Run the first snapshot after the serialized vault update has completed.
    // Calling maybeRunScheduledBackup from inside _writeQueue would enqueue
    // work behind the operation that is awaiting it, creating a queue cycle.
    final prefs = await SharedPreferences.getInstance();
    if (createInitialBackup && _safeBool(prefs, consentKey) == true &&
        (_safeString(prefs, folderKey) ?? '').isNotEmpty) {
      await maybeRunScheduledBackup(force: true);
    }
  }

  static Future<String?> getRecoveryPassphrase() =>
      _channel.invokeMethod<String>('getBackupPassphrase');

  /// Verifies a candidate passphrase against the authenticated manifest before
  /// replacing the device's existing Keystore passphrase. A typo must never
  /// overwrite a working key and silently break access to earlier snapshots.
  static Future<void> verifyRecoveryPassphrase(
    String snapshotName,
    String candidate,
  ) async {
    if (candidate.trim().length < 12) {
      throw ArgumentError('Use a recovery passphrase of at least 12 characters.');
    }
    final prefs = await SharedPreferences.getInstance();
    final treeUri = _safeString(prefs, folderKey);
    if (treeUri == null || treeUri.isEmpty) {
      throw StateError('Choose the folder containing your Resonate backups first.');
    }

    Future<Map<String, dynamic>> readDocument(String relativePath) async {
      final bytes = await _channel.invokeMethod<Uint8List>('readBackupJson', {
        'treeUri': treeUri,
        'snapshotName': snapshotName,
        'relativePath': relativePath,
      });
      if (bytes == null || bytes.isEmpty) {
        throw FormatException('Backup file $relativePath is missing or empty.');
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) {
        throw FormatException('Backup file $relativePath is invalid.');
      }
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }

    final manifest = await readDocument('manifest.json');
    if (manifest['encryption'] != 'AES-256-GCM') {
      throw const FormatException('This snapshot does not use the portable encrypted format.');
    }
    final envelope = await readDocument('manifest.auth.json');
    final decoded = await compute<Map<String, Object?>, Map<String, dynamic>>(
      _decryptBackupPayloadInBackground,
      <String, Object?>{
        'envelope': envelope,
        'passphrase': candidate,
        'context': 'manifest.auth.json',
      },
      debugLabel: 'Verify recovery passphrase',
    );
    if (jsonEncode(decoded) != jsonEncode(manifest)) {
      throw const FormatException(
        'That recovery passphrase does not unlock this backup, or its manifest has been modified.',
      );
    }
  }

  static Future<void> clearRecoveryPassphrase() async {
    final operation = _writeQueue.catchError((_) {}).then((_) async {
      final cleared = await _channel.invokeMethod<bool>('clearBackupPassphrase');
      if (cleared != true) {
        throw StateError('Android could not clear the recovery passphrase.');
      }
      // A worker without its recovery key cannot create a portable encrypted
      // snapshot. Cancel its periodic request immediately rather than letting
      // it wake up later and repeatedly fail.
      await _scheduleWeeklyBackup(false, '', false);
    });
    _writeQueue = operation;
    await operation;
  }


  /// Resolves a restore interrupted by Android process death before the
  /// database helper or playback providers can open the library database.
  static Future<void> recoverInterruptedRestore() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _safeString(prefs, _restoreJournalKey);
    if (raw == null || raw.isEmpty) return;

    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['preferences'] is! Map) {
      throw const FormatException('The interrupted restore journal is invalid.');
    }
    final phase = decoded['phase']?.toString();
    if (phase == 'committed') {
      final finalized = await _channel.invokeMethod<bool>('finalizeBackupDatabaseRestore');
      if (finalized != true) {
        throw StateError('Android could not finalize the committed database restore.');
      }
      // Only progress restores replace the library database. A settings-only
      // restore must not open or mutate the library database during recovery.
      // Older journals without this marker are treated conservatively: they
      // cannot prove that a database replacement occurred.
      if (decoded['includeProgress'] == true) {
        await DatabaseHelper().resetLibraryScanCheckpoints();
      }
      await prefs.remove(_restoreJournalKey);
      DatabaseHelper.clearRestoreFailure();
      return;
    }
    if (phase != 'applying') {
      throw const FormatException('The interrupted restore journal has an unknown phase.');
    }

    // The native side checks for the staged pre-restore DB and rolls it back
    // when activation had occurred, including the kill-before-method-reply case.
    final recovered = await _channel.invokeMethod<bool>(
      'recoverInterruptedBackupDatabaseRestore',
    );
    if (recovered != true) {
      throw StateError('Android could not roll back the interrupted database restore.');
    }
    final rawPreferences = (decoded['preferences'] as Map).map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final snapshot = <String, Object>{};
    for (final entry in rawPreferences.entries) {
      final value = entry.value;
      if (value is bool || value is int || value is double || value is String) {
        snapshot[entry.key] = value;
      } else if (value is List && value.every((item) => item is String)) {
        snapshot[entry.key] = value.cast<String>();
      }
    }
    await _restorePreferencesSnapshot(prefs, snapshot);
    await prefs.remove(_restoreJournalKey);
    DatabaseHelper.clearRestoreFailure();
  }

  static Future<bool> isEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(consentKey) ?? false;

  static Future<bool> includesProgress() async =>
      (await SharedPreferences.getInstance()).getBool(progressConsentKey) ?? false;

  static Future<DateTime?> lastBackupAt() async {
    final raw = (await SharedPreferences.getInstance()).getString(lastBackupKey);
    return raw == null ? null : DateTime.tryParse(raw)?.toLocal();
  }

  static Future<bool> hasDestination() async =>
      ((await SharedPreferences.getInstance()).getString(folderKey) ?? '').isNotEmpty;

  /// Reports capabilities of the Android system SQLite engine used by both
  /// the app database and WorkManager. Settings backups work on all supported
  /// versions; consistent online progress snapshots require SQLite 3.27+.
  static Future<Map<String, dynamic>> backupCapabilities() async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'getBackupCapabilities',
    );
    return result ?? const {
      'sqliteVersion': 'unknown',
      'supportsProgressBackup': false,
    };
  }

  /// Uses the Android document-tree picker. The selected folder is the
  /// backup root; Resonate creates only its Backups and feature-data children.
  static Future<String?> chooseDocumentsFolder() async {
    final selected = await _channel.invokeMapMethod<String, dynamic>('pickBackupFolder');
    final uri = selected?['uri']?.toString();
    if (uri == null || uri.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(folderKey, uri);
    _snapshotCache = null;
    if (_safeBool(prefs, consentKey) == true) {
      final includeProgress = _safeBool(prefs, progressConsentKey) == true;
      await _scheduleWeeklyBackup(true, uri, includeProgress);
    }
    return selected?['name']?.toString() ?? 'Selected folder';
  }

  static String _nextConsentRevision(String? current) {
    final previous = int.tryParse(current ?? '') ?? 0;
    final now = DateTime.now().microsecondsSinceEpoch;
    return (now > previous ? now : previous + 1).toString();
  }

  static Future<void> setConsent({
    required bool enabled,
    required bool includeProgress,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final previousEnabled = _safeBool(prefs, consentKey) ?? false;
    final previousProgress = _safeBool(prefs, progressConsentKey) ?? false;
    final previousConsentRevision = _safeString(prefs, _consentRevisionKey);
    final previousProgressRevision = _safeString(prefs, _progressConsentRevisionKey);
    final consentRevision = _nextConsentRevision(previousConsentRevision);
    final progressRevision = previousProgress == includeProgress
        ? (previousProgressRevision ?? '0')
        : _nextConsentRevision(previousProgressRevision);
    // Persist the new generation before scheduling. An in-flight backup can
    // then detect even a quick off/on cycle, not just the final switch value.
    await prefs.setBool(consentKey, enabled);
    await prefs.setBool(progressConsentKey, includeProgress);
    await prefs.setString(_consentRevisionKey, consentRevision);
    if (previousProgress != includeProgress) {
      await prefs.setString(_progressConsentRevisionKey, progressRevision);
    }
    final treeUri = _safeString(prefs, folderKey) ?? '';
    try {
      await _scheduleWeeklyBackup(enabled, treeUri, enabled && includeProgress);
    } catch (_) {
      // Keep the persisted switches and their generation aligned with the
      // scheduler. A failed enable must not reappear as enabled next launch.
      await prefs.setBool(consentKey, previousEnabled);
      await prefs.setBool(progressConsentKey, previousProgress);
      if (previousConsentRevision == null) {
        await prefs.remove(_consentRevisionKey);
      } else {
        await prefs.setString(_consentRevisionKey, previousConsentRevision);
      }
      if (previousProgressRevision == null) {
        await prefs.remove(_progressConsentRevisionKey);
      } else {
        await prefs.setString(_progressConsentRevisionKey, previousProgressRevision);
      }
      rethrow;
    }
    if (!enabled) {
      _changeDebounce?.cancel();
      _pendingSettingsChange = false;
      _pendingProgressChange = false;
    }
    // Consent changes never wait for a full encrypted snapshot. The UI starts
    // the first snapshot separately after the switches have been persisted.

  }

  static Future<void> _scheduleWeeklyBackup(
    bool enabled,
    String treeUri,
    bool includeProgress,
  ) async {
    final scheduled = await _channel.invokeMethod<bool>('setWeeklyBackupSchedule', {
      'enabled': enabled,
      'treeUri': treeUri,
      'includeProgress': includeProgress,
    });
    if (enabled && scheduled != true) {
      throw StateError('Android could not schedule encrypted weekly backups.');
    }
  }

  /// Call after durable user-setting changes. Bursts of slider/toggle writes
  /// collapse into one snapshot instead of repeatedly writing flash storage.
  static void settingsChanged() {
    if (_restoreInProgress) return;
    _pendingSettingsChange = true;
    _scheduleChangeBackup();
  }

  /// Progress changes are backed up only when the user separately opted into
  /// analysis/history recovery. This avoids creating settings-only snapshots
  /// every time a track is played or analyzed.
  static void progressChanged() {
    if (_restoreInProgress) return;
    _pendingProgressChange = true;
    _scheduleChangeBackup();
  }

  static void _scheduleChangeBackup() {
    _changeDebounce?.cancel();
    // Coalesce slider drags, database writes and learned-memory updates into
    // one quiet-period snapshot instead of repeatedly writing flash storage.
    _changeDebounce = Timer(const Duration(seconds: 30), () {
      _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
        final settingsChanged = _pendingSettingsChange;
        final progressChanged = _pendingProgressChange;
        _pendingSettingsChange = false;
        _pendingProgressChange = false;
        try {
          final prefs = await SharedPreferences.getInstance();
          if (_safeBool(prefs, consentKey) != true) return;
          final progressAllowed = _safeBool(prefs, progressConsentKey) == true;
          if (!settingsChanged && (!progressChanged || !progressAllowed)) return;
          await prefs.setString(lastChangeKey, DateTime.now().toUtc().toIso8601String());
          await _createBackup(
            reason: settingsChanged ? 'settings_changed' : 'progress_changed',
          );
        } catch (error, stackTrace) {
          // A background backup failure must never escape into Flutter's
          // platform dispatcher as an uncaught asynchronous exception.
          debugPrint('Resonate change-triggered backup failed: $error\\n$stackTrace');
        }
      });
    });
  }

  /// Weekly cadence is checked whenever Resonate is opened/resumed. Android
  /// may defer work while the app is force-stopped or the device is idle.
  static Future<void> maybeRunScheduledBackup({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (_safeBool(prefs, consentKey) != true) return;
    final last = DateTime.tryParse(_safeString(prefs, lastBackupKey) ?? '');
    final changed = DateTime.tryParse(_safeString(prefs, lastChangeKey) ?? '');
    final weeklyDue = last == null ||
        DateTime.now().difference(last) >= const Duration(days: 7);
    final changedSinceBackup = changed != null && (last == null || changed.isAfter(last));
    if (force || weeklyDue || changedSinceBackup) {
      _writeQueue = _writeQueue.catchError((_) {}).then((_) => _createBackup(
            reason: force ? 'consent_enabled' : changedSinceBackup ? 'settings_changed' : 'weekly',
          ));
      await _writeQueue;
    }
  }

  /// Complete, directly importable EQ/DSP document for the Equalizer screen.
  static Future<List<Map<String, dynamic>>> listSnapshots() async {
    final prefs = await SharedPreferences.getInstance();
    final treeUri = _safeString(prefs, folderKey);
    if (treeUri == null || treeUri.isEmpty) {
      _snapshotCache = const [];
      return const [];
    }
    final raw = await _channel.invokeListMethod<dynamic>('listBackupSnapshots', {
      'treeUri': treeUri,
    });
    final snapshots = (raw ?? const [])
        .whereType<Map>()
        .map((item) => item.map((key, value) => MapEntry(key.toString(), value)))
        .toList(growable: false);
    _snapshotCache = snapshots;
    return snapshots.map((item) => Map<String, dynamic>.from(item)).toList();
  }

  static Future<Map<String, dynamic>> _readSnapshotJson(
    String treeUri,
    String snapshotName,
    String relativePath, {
    bool requireEncryption = false,
  }) async {
    final bytes = await _channel.invokeMethod<Uint8List>('readBackupJson', {
      'treeUri': treeUri,
      'snapshotName': snapshotName,
      'relativePath': relativePath,
    });
    if (bytes == null || bytes.isEmpty) {
      throw FormatException('Backup file $relativePath is empty.');
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) throw FormatException('Backup file $relativePath is invalid.');
    final document = decoded.map((key, value) => MapEntry(key.toString(), value));
    if (document['format'] == 'resonate_encrypted_payload') {
      final passphrase = await getRecoveryPassphrase();
      if (passphrase == null || passphrase.isEmpty) {
        throw StateError('Configure the recovery passphrase before restoring this backup.');
      }
      final payload = await compute<Map<String, Object?>, Map<String, dynamic>>(
        _decryptBackupPayloadInBackground,
        <String, Object?>{
          'envelope': document,
          'passphrase': passphrase,
          'context': _encryptionContext(relativePath),
        },
        debugLabel: 'Resonate backup decryption',
      );
      return payload;
    }
    // Plaintext is accepted only for explicitly identified legacy snapshots.
    // An encrypted manifest requires every payload to use the authenticated
    // envelope; otherwise an attacker could replace one file with plaintext.
    if (requireEncryption) {
      throw FormatException('Encrypted backup file $relativePath is unexpectedly plaintext.');
    }
    return document;
  }

  /// Validates all configuration documents before applying them. If progress
  /// is selected, the native side validates SQLite integrity and preserves the
  /// current database before atomically activating the restored copy.
  /// Serializes restore with all backup writes so no snapshot can capture
  /// a partially applied configuration or database transition.
  static Future<Map<String, dynamic>?> restoreSnapshot(
    String snapshotName, {
    required bool includeProgress,
    void Function(String stage)? onProgress,
  }) async {
    _changeDebounce?.cancel();
    Map<String, dynamic>? verification;
    _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
      _restoreInProgress = true;
      await TaskNotificationService.update(
        taskId: 'backup_restore',
        title: 'Resonate restore',
        detail: 'Preparing to restore the selected recovery snapshot.',
        status: 'running',
        ongoing: true,
      );
      try {
        verification = await _restoreSnapshotInternal(
          snapshotName,
          includeProgress: includeProgress,
          onProgress: (stage) {
            onProgress?.call(stage);
            unawaited(TaskNotificationService.update(
              taskId: 'backup_restore',
              title: 'Resonate restore',
              detail: stage,
              status: 'running',
              ongoing: true,
            ));
          },
        );
        await TaskNotificationService.update(
          taskId: 'backup_restore',
          title: 'Resonate restore',
          detail: 'Recovery snapshot restored successfully.',
          status: 'completed',
          ongoing: false,
        );
      } catch (error) {
        final committed = error is RestoreCommittedException;
        await TaskNotificationService.update(
          taskId: 'backup_restore',
          title: 'Resonate restore',
          detail: committed
              ? 'Restored data is committed. Final cleanup will resume when Resonate next starts.'
              : 'Restore failed or was rolled back. Your previous library remains protected.',
          status: committed ? 'paused' : 'failed',
          ongoing: false,
        );
        rethrow;
      } finally {
        _restoreInProgress = false;
      }
    });
    await _writeQueue;
    return verification;
  }

  static Future<Map<String, dynamic>?> _restoreSnapshotInternal(
    String snapshotName, {
    required bool includeProgress,
    void Function(String stage)? onProgress,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final treeUri = _safeString(prefs, folderKey);
    if (treeUri == null || treeUri.isEmpty) {
      throw StateError('Choose the folder containing your Resonate backups first.');
    }

    onProgress?.call('Checking backup integrity…');
    final manifest = await _readSnapshotJson(treeUri, snapshotName, 'manifest.json');
    final format = manifest['format'];
    final encryptedSnapshot = manifest['encryption'] == 'AES-256-GCM';
    if (manifest['encryption'] != null && !encryptedSnapshot) {
      throw const FormatException('This backup uses an unsupported encryption format.');
    }
    if (format != 'resonate_recovery_backup' &&
        format != 'resonate_weekly_recovery_snapshot') {
      throw const FormatException('This is not a supported Resonate recovery backup.');
    }
    if (manifest['encryption'] == 'AES-256-GCM') {
      final authenticatedManifest = await _readSnapshotJson(
        treeUri, snapshotName, 'manifest.auth.json',
        requireEncryption: true,
      );
      if (jsonEncode(authenticatedManifest) != jsonEncode(manifest)) {
        throw const FormatException(
          'Backup manifest authentication failed. The snapshot may have been modified.',
        );
      }
    }
    onProgress?.call('Decrypting saved settings…');
    final general = await _readSnapshotJson(
      treeUri, snapshotName, 'Settings/general_settings.json',
      requireEncryption: encryptedSnapshot,
    );
    final equalizer = await _readSnapshotJson(
      treeUri, snapshotName, 'Equalizer/equalizer.json',
      requireEncryption: encryptedSnapshot,
    );
    final intelligence = await _readSnapshotJson(
      treeUri, snapshotName, 'Intelligence/intelligence_settings.json',
      requireEncryption: encryptedSnapshot,
    );

    if (general['format'] != 'resonate_general_settings' ||
        equalizer['format'] != 'resonate_equalizer_settings' &&
            equalizer['format'] != 'resonate_equalizer_backup') {
      throw const FormatException('Backup configuration formats are not recognized.');
    }
    if (intelligence['format'] != 'resonate_intelligence_settings' ||
        intelligence['version'] != 1 ||
        intelligence['settings'] is! Map) {
      throw const FormatException('Intelligence settings backup is invalid or unsupported.');
    }
    if (intelligence['mix'] != null && intelligence['mix'] is! Map) {
      throw const FormatException('Intelligence mix settings backup is invalid.');
    }
    final rawSettings = general['settings'];
    if (rawSettings is! Map) throw const FormatException('General settings are missing.');
    final dsp = equalizer['dsp'];
    if (dsp is! Map) throw const FormatException('DSP settings are missing.');
    final validatedDsp = DspSettings.fromJson(
      dsp.map((key, value) => MapEntry(key.toString(), value)),
    );

    if (manifest['schemaVersion'] != schemaVersion ||
        general['version'] != 1 ||
        equalizer['version'] != 1) {
      throw const FormatException('This backup uses an unsupported schema version.');
    }
    final hasProgress = manifest['includesProgress'] == true ||
        (manifest['includes'] is Map &&
            (manifest['includes'] as Map)['analysisProgressAndListeningHistory'] == true);
    Map<String, dynamic>? memoryDocument;
    if (includeProgress) {
      final snapshots = await listSnapshots();
      final matches = snapshots.where((item) => item['name'] == snapshotName).toList();
      final selected = matches.isEmpty ? null : matches.first;
      if (!hasProgress || selected?['hasProgress'] != true) {
        throw const FormatException('This backup does not contain a complete library progress database.');
      }
      memoryDocument = await _readSnapshotJson(
        treeUri, snapshotName, 'Progress/intelligence_memory.json',
        requireEncryption: encryptedSnapshot,
      );
      if (memoryDocument['format'] != 'resonate_intelligence_memory' ||
          memoryDocument['memory'] is! Map) {
        throw const FormatException('Intelligence memory backup is invalid.');
      }
    }

    // A full restore is explicit consent to handle library progress. Preserve
    // the current database in the safety snapshot even if ongoing progress
    // backups were previously disabled, before changing any app state.
    // Restore already owns the serialized write queue. Enqueueing and
    // awaiting another task behind this same queue would deadlock on itself.
    onProgress?.call('Creating a safety snapshot of the current app…');
    await _createBackup(
      reason: 'pre_restore',
      allowWhenDisabled: true,
      forceIncludeProgress: includeProgress,
    );

    // Capture all local preferences, including device-specific grants and
    // backup consent, so a failed restore can return to the exact prior state.
    final previousPreferences = <String, Object>{};
    for (final key in prefs.getKeys()) {
      final value = prefs.get(key);
      if (value != null) previousPreferences[key] = value;
    }
    var databaseRestoreAttempted = false;
    Map<String, dynamic>? databaseVerification;
    var restoreCommitted = false;
    var databaseGateHeld = false;
    Object? databaseGateFailure;
    // Persist the pre-restore settings before touching either the database or
    // preferences. Android may kill the process at any await boundary.
    await prefs.setString(_restoreJournalKey, jsonEncode({
      'phase': 'applying',
      'preferences': previousPreferences,
    }));
    try {
      if (includeProgress) {
        onProgress?.call('Restoring the saved library and analysis database…');
        await DatabaseHelper.closeForRestore();
        databaseGateHeld = true;
        // The native side may activate the DB even if the method-channel reply
        // is lost during an activity/process lifecycle transition. Record the
        // attempt before crossing the channel so the catch path always asks
        // native code to roll back an ambiguous outcome.
        databaseRestoreAttempted = true;
        try {
          databaseVerification = await _channel.invokeMapMethod<String, dynamic>(
            'restoreBackupDatabase',
            {'treeUri': treeUri, 'snapshotName': snapshotName},
          );
          if (databaseVerification?['verified'] != true ||
              databaseVerification?['schemaVersion'] != 11 ||
              databaseVerification?['rowCounts'] is! Map) {
            throw StateError('Android did not verify the activated schema-11 library database and its row counts.');
          }
        } on PlatformException catch (error) {
          // Ordinary native failures leave the old database in place (or have
          // already reactivated it). Only recovery-required failures should
          // enter Dart's rollback path; validation failures have no old-copy
          // file to roll back to.
          if (error.code == 'BACKUP_DATABASE_RESTORE_FAILED') {
            databaseRestoreAttempted = false;
          }
          rethrow;
        }
      }

    onProgress?.call('Applying playback and appearance settings…');
    for (final entry in rawSettings.entries) {
      final key = entry.key.toString();
      if (!_isPortablePreference(key)) continue;
      final value = entry.value;
      if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is int) {
        await prefs.setInt(key, value);
      } else if (value is double) {
        await prefs.setDouble(key, value);
      } else if (value is String) {
        await prefs.setString(key, value);
      } else if (value is List && value.every((item) => item is String)) {
        await prefs.setStringList(key, value.cast<String>());
      }
    }

    onProgress?.call('Applying EQ and DSP settings…');
    await DspSettings.save(validatedDsp);
    await prefs.setString(
      'equalizer_custom_presets_v1',
      jsonEncode(equalizer['customPresets'] is List ? equalizer['customPresets'] : const []),
    );
    await prefs.setString(
      'resonate_custom_sound_profiles_v1',
      jsonEncode(equalizer['customSoundProfiles'] is List ? equalizer['customSoundProfiles'] : const []),
    );
    onProgress?.call('Applying Intelligence settings…');
    await IntelligenceSettingsStore.importSettings(intelligence);
    final intelligenceValues = intelligence['settings'];
    if (intelligenceValues is Map) {
      if (intelligenceValues['intelligenceEnabled'] is bool) {
        await prefs.setBool('intelligence_enabled', intelligenceValues['intelligenceEnabled'] as bool);
      }
      if (intelligenceValues['autonomy'] is num) {
        await prefs.setInt('intelligence_autonomy', (intelligenceValues['autonomy'] as num).round().clamp(0, 2));
      }
      if (intelligenceValues['autopilotGraduated'] is bool) {
        await prefs.setBool('intelligence_autopilot_graduated', intelligenceValues['autopilotGraduated'] as bool);
      }
    }

    final mix = intelligence['mix'];
    if (mix is Map) {
      if (mix['targetMinutes'] is num) {
        await IntelligenceMixSettingsStore.setTargetMinutes((mix['targetMinutes'] as num).round());
      }
      if (mix['longFormEnabled'] is bool) {
        await IntelligenceMixSettingsStore.setLongFormEnabled(mix['longFormEnabled'] as bool);
      }
      if (mix['minimumLongFormMinutes'] is num) {
        await IntelligenceMixSettingsStore.setMinimumLongFormMinutes((mix['minimumLongFormMinutes'] as num).round());
      }
      if (mix['replaySensitivity'] is num) {
        await IntelligenceMixSettingsStore.setReplaySensitivity((mix['replaySensitivity'] as num).round());
      }
      if (mix['autoEvolutionEnabled'] is bool) {
        await IntelligenceMixSettingsStore.setAutoEvolutionEnabled(mix['autoEvolutionEnabled'] as bool);
      }
    }

    if (includeProgress) {
      onProgress?.call('Restoring listening and analysis preferences…');
      final memoryValues = (memoryDocument!['memory'] as Map);
      for (final key in _progressPreferenceKeys) {
        // Older schema-1 backups stored some learned preferences in the
        // general settings payload. Accept that legacy location only during
        // an explicitly consented full-progress restore.
        final value = memoryValues[key] ?? rawSettings[key];
        if (value is String) await prefs.setString(key, value);
        if (value is bool) await prefs.setBool(key, value);
        if (value is int) await prefs.setInt(key, value);
        if (value is double) await prefs.setDouble(key, value);
        if (value is List && value.every((item) => item is String)) {
          await prefs.setStringList(key, value.cast<String>());
        }
      }
    }
      // Once settings and the optional DB are fully applied, mark the restore
      // committed before deleting the rollback DB. Startup then finishes cleanup
      // rather than reverting a restore that had already completed logically.
      onProgress?.call('Committing restored data…');
      final committedJournalSaved = await prefs.setString(
        _restoreJournalKey,
        jsonEncode({
          'phase': 'committed',
          'includeProgress': includeProgress,
          'preferences': previousPreferences,
        }),
      );
      if (!committedJournalSaved) {
        throw StateError('Could not durably record the committed restore journal.');
      }
      // From this durable journal write onward, startup recovery must finish
      // the committed restore. Never roll back merely because a later native
      // finalization reply was lost or a post-commit cleanup step failed.
      restoreCommitted = true;
      if (includeProgress) {
        onProgress?.call('Finalizing restored library database…');
        final finalized = await _channel.invokeMethod<bool>('finalizeBackupDatabaseRestore');
        if (finalized != true) {
          throw StateError('Android did not confirm finalization of the restored library database.');
        }
        // The native replacement is now finalized and the committed journal
        // guarantees startup recovery can finish if the following refresh fails.
        // Release the restore gate before using DatabaseHelper.database: that
        // getter deliberately waits while the gate is held, so resetting scan
        // checkpoints here without releasing it would deadlock forever at stage 11.
        DatabaseHelper.finishRestore();
        databaseGateHeld = false;

        // The restored database's scan cursor may not describe the current
        // MediaStore contents or this device's SAF permissions. Start fresh.
        onProgress?.call('Refreshing restored library scan state…');
        await DatabaseHelper().resetLibraryScanCheckpoints();
      }
      onProgress?.call('Finalizing restored settings…');
      await prefs.remove(_restoreJournalKey);
      BackupChangeTracker.changed();
      return includeProgress ? databaseVerification : null;
    } catch (error, stackTrace) {
      // The committed journal is the point of no return. A failed or lost
      // finalization response is ambiguous; leave the journal intact so
      // startup can retry native finalization and cleanup instead of rolling
      // back settings or a database that may already be committed.
      if (restoreCommitted) {
        Error.throwWithStackTrace(RestoreCommittedException(error), stackTrace);
      }
      // Before finalization, retain the applying journal until both database
      // and preferences have been restored to their pre-restore state.
      await prefs.setString(_restoreJournalKey, jsonEncode({
        'phase': 'applying',
        'preferences': previousPreferences,
      }));
      final rollbackErrors = <String>[];
      if (databaseRestoreAttempted) {
        try {
          final rolledBack = await _channel.invokeMethod<bool>('rollbackBackupDatabase');
          if (rolledBack != true) {
            throw StateError('Android did not confirm rollback of the library database.');
          }
        } catch (rollbackError) {
          rollbackErrors.add('Library rollback failed: $rollbackError');
        }
      }
      try {
        await _restorePreferencesSnapshot(prefs, previousPreferences);
      } catch (rollbackError) {
        rollbackErrors.add('Settings rollback failed: $rollbackError');
      }
      if (rollbackErrors.isEmpty) {
        await prefs.remove(_restoreJournalKey);
      }
      if (rollbackErrors.isNotEmpty) {
        databaseGateFailure = StateError(rollbackErrors.join(' '));
        throw StateError(
          'Restore failed: $error. ${rollbackErrors.join(' ')} '
          'The pre-restore safety snapshot has been retained for recovery.',
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    } finally {
      if (databaseGateHeld) {
        DatabaseHelper.finishRestore(failure: databaseGateFailure);
      }
    }
  }

  static Future<String> exportEqualizerJson() async {
    final prefs = await SharedPreferences.getInstance();
    final document = <String, dynamic>{
      'format': 'resonate_equalizer_settings',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'dsp': (await DspSettings.load()).toJson(),
      'customPresets': _decodeList(_safeString(prefs, 'equalizer_custom_presets_v1')),
      'customSoundProfiles': _decodeList(_safeString(prefs, 'resonate_custom_sound_profiles_v1')),
    };
    return const JsonEncoder.withIndent('  ').convert(document);
  }

  /// Validates a complete EQ/DSP export before the UI applies any part of it.
  /// Returns parsed models and raw preset data without mutating local settings.
  static Future<Map<String, dynamic>> importEqualizerJson(String source) async {
    if (source.length > 1024 * 1024) {
      throw const FormatException('EQ settings files must be smaller than 1 MB.');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const FormatException('This file is not valid JSON.');
    }
    if (decoded is! Map) {
      throw const FormatException('Expected a Resonate EQ/DSP settings bundle.');
    }
    var bundle = Map<String, dynamic>.from(decoded);

    // EQ documents inside a recovery snapshot use the same authenticated
    // envelope as the other backup payloads. Their AAD context is stable even
    // when selected through Android's document picker (which may hide the
    // original SAF path).
    if (bundle['format'] == 'resonate_encrypted_payload') {
      final passphrase = await getRecoveryPassphrase();
      if (passphrase == null || passphrase.isEmpty) {
        throw StateError(
          'This EQ/DSP file is encrypted. Set or enter the recovery passphrase before importing it.',
        );
      }
      bundle = await compute<Map<String, Object?>, Map<String, dynamic>>(
        _decryptBackupPayloadInBackground,
        <String, Object?>{
          'envelope': bundle,
          'passphrase': passphrase,
          'context': 'Equalizer/equalizer.json',
        },
        debugLabel: 'Resonate EQ settings decryption',
      );
    }

    // Accept both the complete portable EQ bundle and a standalone DSP
    // settings document. Older Resonate builds exposed DSP-only JSON, while
    // newer builds export the complete bundle. Reject unrelated JSON, but do
    // not force users to manually wrap a valid DSP settings document.
    final format = bundle['format'];
    final wrappedDsp = bundle['dsp'] ?? bundle['settings'];
    final isCompleteBundle =
        (format == 'resonate_equalizer_settings' ||
            format == 'resonate_equalizer_backup') &&
        bundle['version'] == 1 &&
        wrappedDsp is Map;
    final isStandaloneDsp = wrappedDsp == null &&
        (bundle.containsKey('eqBandGainsDb') ||
            bundle.containsKey('parametricEqBands')) &&
        bundle['version'] is num;
    final isLegacyDspWrapper =
        format == 'resonate_dsp_settings' &&
        wrappedDsp is Map &&
        bundle['version'] is num;
    if (!isCompleteBundle && !isStandaloneDsp && !isLegacyDspWrapper) {
      throw const FormatException(
        'Unsupported JSON. Choose a Resonate EQ/DSP export or a Resonate DSP settings file.',
      );
    }

    final dspSource = isStandaloneDsp ? bundle : wrappedDsp as Map;
    final dspMap = dspSource.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final dsp = DspSettings.fromJson(dspMap);

    final rawPresets = bundle['customPresets'] ?? const [];
    if (rawPresets is! List || rawPresets.length > 100) {
      throw const FormatException('Custom EQ preset data is malformed or oversized.');
    }
    for (final item in rawPresets) {
      if (item is! Map) {
        throw const FormatException('A custom EQ preset entry is malformed.');
      }
      final preset = Map<String, dynamic>.from(item);
      final name = preset['name'];
      final category = preset['category'];
      final gains = preset['gains'];
      if (name is! String || name.trim().isEmpty || name.length > 64 ||
          category is! String || category.trim().isEmpty ||
          gains is! List ||
          (gains.length != 10 && gains.length != 31) ||
          gains.any((value) =>
              value is! num ||
              !value.toDouble().isFinite ||
              value.toDouble() < -12 ||
              value.toDouble() > 12)) {
        throw const FormatException('A custom EQ preset contains invalid fields or gains.');
      }
    }

    final rawProfiles = bundle['customSoundProfiles'] ?? const [];
    if (rawProfiles is! List || rawProfiles.length > 100) {
      throw const FormatException('Custom sound profile data is malformed or oversized.');
    }
    final profiles = <ResonateSoundProfile>[];
    for (final item in rawProfiles) {
      if (item is! Map) {
        throw const FormatException('A custom sound profile entry is malformed.');
      }
      final profile = ResonateSoundProfile.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (profile.name.length > 64 ||
          profile.description.length > 280 ||
          profile.settings.eqBandGainsDb.length > 31 ||
          profile.settings.parametricEqBands.length > 31) {
        throw const FormatException('A custom sound profile exceeds supported limits.');
      }
      profiles.add(profile);
    }

    return {
      'dsp': dsp,
      'customPresets': rawPresets,
      'customSoundProfiles': profiles,
    };
  }

  static Future<void> createBackupNow() async {
    // A manual backup is an explicit user action and must remain available
    // even when recurring automatic backups are paused.
    _writeQueue = _writeQueue.catchError((_) {}).then((_) => _createBackup(
          reason: 'manual',
          allowWhenDisabled: true,
        ));
    await _writeQueue;
  }

  static Future<void> _createBackup({
    required String reason,
    bool allowWhenDisabled = false,
    bool forceIncludeProgress = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (_safeBool(prefs, consentKey) != true && !allowWhenDisabled) return;
    final treeUri = _safeString(prefs, folderKey);
    if (treeUri == null || treeUri.isEmpty) {
      throw StateError('Choose a Documents folder before creating backups.');
    }
    final consentRevision = _safeString(prefs, _consentRevisionKey) ?? '0';
    final progressConsentRevision =
        _safeString(prefs, _progressConsentRevisionKey) ?? '0';

    final recoveryPassphrase = await getRecoveryPassphrase();
    if (recoveryPassphrase == null || recoveryPassphrase.isEmpty) {
      throw StateError('Set a recovery passphrase before creating encrypted backups.');
    }
    // Capture once so every file in this snapshot, including the streamed
    // SQLite database, is encrypted with the same key if the user changes the
    // locally stored passphrase while a backup is in progress.
    final appVersion = await _channel
        .invokeMethod<String>('getAppVersion')
        .then((value) => value ?? 'unknown')
        .catchError((_) => 'unknown');
    final now = DateTime.now().toUtc();
    final stamp = '${now.toIso8601String().replaceAll(':', '-').replaceAll('.', '-')}_${now.microsecondsSinceEpoch}';
    final snapshotName = 'resonate_backup_$stamp';
    final pendingName = '.$snapshotName.pending';
    final base = 'Backups/$pendingName';
    final progressRequested =
        forceIncludeProgress || _safeBool(prefs, progressConsentKey) == true;
    // Settings-only snapshots do not depend on the native SQLite probe.
    // Progress snapshots use the native streaming AES-GCM writer and are
    // rejected before publication if the device cannot create a consistent
    // SQLite snapshot.
    final capabilities = progressRequested
        ? await backupCapabilities()
        : const <String, dynamic>{'supportsProgressBackup': false};
    final progressSupported = capabilities['supportsProgressBackup'] == true;
    if (forceIncludeProgress && !progressSupported) {
      final version = capabilities['sqliteVersion']?.toString() ?? 'unknown';
      throw StateError(
        'This device uses SQLite $version. A safe pre-restore progress snapshot '
        'requires SQLite 3.27 or newer, so a full restore is blocked to protect '
        'your current library. Settings-only backups and restores remain available.',
      );
    }
    // On older Android SQLite builds, preserve the settings backup and mark
    // the snapshot as settings-only rather than attempting an unsafe DB copy.
    final includeProgress = progressRequested && progressSupported;
    final progressBackupStatus = !progressRequested
        ? 'not_requested'
        : includeProgress
            ? 'complete'
            : 'unavailable_sqlite_${capabilities['sqliteVersion']?.toString() ?? 'unknown'}';

    final general = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      if (!_isPortablePreference(key)) continue;
      final value = prefs.get(key);
      if (value is bool || value is int || value is double || value is String ||
          value is List<String>) {
        general[key] = value;
      }
    }

    final eq = <String, dynamic>{
      'format': 'resonate_equalizer_backup',
      'version': 1,
      'exportedAt': now.toIso8601String(),
      'dsp': (await DspSettings.load()).toJson(),
      'customPresets': _decodeList(_safeString(prefs, 'equalizer_custom_presets_v1')),
      'customSoundProfiles': _decodeList(_safeString(prefs, 'resonate_custom_sound_profiles_v1')),
    };
    final intelligence = await IntelligenceSettingsStore.exportSettings();
    // All direct exports share one generation timestamp, allowing later
    // integrity checks to detect a mixed set if a backup is interrupted.
    intelligence['exportedAt'] = now.toIso8601String();
    intelligence['mix'] = {
      'targetMinutes': await IntelligenceMixSettingsStore.targetMinutes(),
      'longFormEnabled': await IntelligenceMixSettingsStore.longFormEnabled(),
      'minimumLongFormMinutes': await IntelligenceMixSettingsStore.minimumLongFormMinutes(),
      'replaySensitivity': await IntelligenceMixSettingsStore.replaySensitivity(),
      'autoEvolutionEnabled': await IntelligenceMixSettingsStore.autoEvolutionEnabled(),
    };
    intelligence['settings']['intelligenceEnabled'] =
        _safeBool(prefs, 'intelligence_enabled') ?? true;
    intelligence['settings']['autonomy'] =
        prefs.getInt('intelligence_autonomy') ?? 1;
    intelligence['settings']['autopilotGraduated'] =
        _safeBool(prefs, 'intelligence_autopilot_graduated') ?? false;

    final manifest = <String, dynamic>{
      'format': 'resonate_recovery_backup',
      'encryption': 'AES-256-GCM',
      'schemaVersion': schemaVersion,
      'createdAt': now.toIso8601String(),
      'reason': reason,
      'progressBackupStatus': progressBackupStatus,
      'sqliteVersion': capabilities['sqliteVersion']?.toString() ?? 'not_checked',
      'appVersion': appVersion,
      'consentRevision': consentRevision,
      'progressConsentRevision': progressConsentRevision,
      'includesProgress': includeProgress,
      'includes': {
        'generalSettings': true,
        'equalizerAndDsp': true,
        'intelligenceSettings': true,
        'analysisProgressAndListeningHistory': includeProgress,
        'savedQueueAndMixHistory': includeProgress,
        'learnedDjAndEqualizerState': includeProgress,
        'intelligenceLearningMemory': includeProgress,
      },
      'restoreNote': 'Music files are not included. Track analysis reconnects when the original files are available again.',
    };

    await TaskNotificationService.update(
      taskId: 'backup_creation',
      title: 'Resonate backup',
      detail: 'Preparing an encrypted recovery snapshot.',
      status: 'running',
      ongoing: true,
    );
    // Write payloads first and manifest last. A manifest therefore means the
    // snapshot completed; an interrupted write cannot look like a good backup.
    var published = false;
    try {
    await _writeJson(treeUri, '$base/Settings/general_settings.json', {
      'format': 'resonate_general_settings',
      'version': 1,
      'exportedAt': now.toIso8601String(),
      'settings': general,
    }, passphrase: recoveryPassphrase);
    await _writeJson(treeUri, '$base/Equalizer/equalizer.json', eq, passphrase: recoveryPassphrase);
    await _writeJson(treeUri, '$base/Intelligence/intelligence_settings.json', intelligence, passphrase: recoveryPassphrase);

    if (includeProgress) {
      manifest['progressDatabase'] = await _writeProgressData(
        treeUri, base, prefs, now, recoveryPassphrase,
      );
    }
    await _writePlainJson(treeUri, '$base/manifest.json', manifest);
    await _writeJson(treeUri, '$base/manifest.auth.json', manifest, passphrase: recoveryPassphrase);
    // Check consent generations and the key again before publication. This
    // rejects snapshots whose privacy choices changed while encryption ran.
    final latestPrefs = await SharedPreferences.getInstance();
    if (!allowWhenDisabled &&
        (_safeBool(latestPrefs, consentKey) != true ||
            _safeString(latestPrefs, _consentRevisionKey) != consentRevision)) {
      throw StateError('Automatic backup consent changed while this snapshot was being created.');
    }
    if (includeProgress && !forceIncludeProgress &&
        (_safeBool(latestPrefs, progressConsentKey) != true ||
            _safeString(latestPrefs, _progressConsentRevisionKey) != progressConsentRevision)) {
      throw StateError('Analysis and listening-progress consent changed while this snapshot was being created.');
    }
    if (_safeString(latestPrefs, folderKey) != treeUri) {
      throw StateError('The backup destination changed while this snapshot was being created.');
    }
    if (await getRecoveryPassphrase() != recoveryPassphrase) {
      throw StateError('The recovery passphrase changed while this snapshot was being created.');
    }
    // Publish only after all payloads and the manifest have been written and
    // the latest consent/key state has been authenticated by Android.
    await _channel.invokeMethod<String>('publishBackupSnapshot', {
      'treeUri': treeUri,
      'pendingName': pendingName,
      'snapshotName': snapshotName,
      'passphrase': recoveryPassphrase,
    });
    published = true;
    await prefs.setString(lastBackupKey, now.toIso8601String());
    await TaskNotificationService.update(
      taskId: 'backup_creation',
      title: 'Resonate backup',
      detail: 'Encrypted recovery snapshot saved and verified.',
      status: 'completed',
      ongoing: false,
    );
    try {
      await _channel.invokeMethod<int>('pruneBackupSnapshots', {
        'treeUri': treeUri,
        'keepCount': 30,
      });
    } catch (error) {
      debugPrint('Recovery snapshot was saved, but retention cleanup failed: $error');
    }
    } finally {
      if (!published) {
        await TaskNotificationService.update(
          taskId: 'backup_creation',
          title: 'Resonate backup',
          detail: 'Backup did not complete. The incomplete snapshot was not published.',
          status: 'failed',
          ongoing: false,
        );
        try {
          await _channel.invokeMethod<bool>('discardBackupSnapshot', {
            'treeUri': treeUri,
            'pendingName': pendingName,
          });
        } catch (error) {
          debugPrint('Could not discard incomplete recovery snapshot: $error');
        }
      }
    }
  }

  static Future<Map<String, dynamic>> _writeProgressData(
    String treeUri,
    String base,
    SharedPreferences prefs,
    DateTime exportedAt,
    String passphrase,
  ) async {
    final db = await DatabaseHelper().database;
    final dbPath = p.join(await getDatabasesPath(), 'resonate.db');
    final dbFile = File(dbPath);
    if (!await dbFile.exists() || await dbFile.length() == 0) {
      throw StateError(
        'The library database is unavailable, so a complete progress backup cannot be created.',
      );
    }
    Map<String, dynamic> databaseMetadata;
    {
      // VACUUM INTO materializes a consistent SQLite snapshot while SQLite
      // coordinates concurrent readers/writers. Copying the live DB after a
      // WAL checkpoint can still race with a new write to the WAL file.
      final snapshotPath = p.join(
        await getDatabasesPath(),
        'resonate_backup_snapshot_${DateTime.now().microsecondsSinceEpoch}.db',
      );
      final escapedPath = snapshotPath.replaceAll("'", "''");
      try {
        await db.execute("VACUUM INTO '$escapedPath'");
        final snapshotFile = File(snapshotPath);
        if (!await snapshotFile.exists() || await snapshotFile.length() == 0) {
          throw StateError('SQLite did not produce a complete progress snapshot.');
        }
        final validationDb = await openDatabase(snapshotPath, readOnly: true);
        late final Map<String, int> rowCounts;
        late final int schemaVersion;
        try {
          final integrity = await validationDb.rawQuery('PRAGMA integrity_check');
          if (integrity.isEmpty || integrity.first.values.first != 'ok') {
            throw StateError('The generated library snapshot failed integrity validation.');
          }
          schemaVersion = (await validationDb.rawQuery('PRAGMA user_version')).single.values.single as int;
          const tables = <String>[
            'songs', 'playlists', 'playlist_songs', 'favorites', 'listening_events',
            'song_dj_analysis', 'song_dj_profiles', 'dj_waveform_chunks',
            'dj_waveform_manifests', 'dj_mix_projects',
          ];
          rowCounts = <String, int>{};
          for (final table in tables) {
            final rows = await validationDb.rawQuery('SELECT COUNT(*) AS count FROM $table');
            rowCounts[table] = (rows.single['count'] as num).toInt();
          }
          if (schemaVersion != 11) {
            throw StateError('The library snapshot uses schema $schemaVersion; Resonate requires schema 11.');
          }
        } finally {
          await validationDb.close();
        }
        final written = await _channel.invokeMethod<bool>('writeBackupEncryptedDatabaseFromPath', {
          'treeUri': treeUri,
          'relativePath': '$base/Progress/resonate_library.db',
          'mimeType': 'application/vnd.sqlite3',
          'sourcePath': snapshotFile.path,
          'passphrase': passphrase,
        });
        if (written != true) {
          throw StateError('Android did not confirm writing the library progress snapshot.');
        }
        databaseMetadata = {'schemaVersion': schemaVersion, 'rowCounts': rowCounts};
      } finally {
        final snapshotFile = File(snapshotPath);
        if (await snapshotFile.exists()) await snapshotFile.delete();
      }
    }

    final memory = <String, dynamic>{};
    for (final key in _progressPreferenceKeys) {
      final value = prefs.get(key);
      if (value != null) memory[key] = value;
    }
    final memoryDocument = {
      'format': 'resonate_intelligence_memory',
      'version': 1,
      'exportedAt': exportedAt.toIso8601String(),
      'memory': memory,
    };
    await _writeJson(treeUri, '$base/Progress/intelligence_memory.json', memoryDocument, passphrase: passphrase);
    await _writeJson(treeUri, 'Intelligence/intelligence_memory.json', memoryDocument, passphrase: passphrase);
    return databaseMetadata;
  }

  /// Reapplies the exact SharedPreferences state captured before restore.
  static Future<void> _restorePreferencesSnapshot(
    SharedPreferences prefs,
    Map<String, Object> snapshot,
  ) async {
    // Preserve the journal until the caller confirms both DB and settings
    // rollback succeeded; clearing it early would make a failed recovery opaque.
    final journal = _safeString(prefs, _restoreJournalKey);
    await prefs.clear();
    for (final entry in snapshot.entries) {
      final key = entry.key;
      final value = entry.value;
      if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is int) {
        await prefs.setInt(key, value);
      } else if (value is double) {
        await prefs.setDouble(key, value);
      } else if (value is String) {
        await prefs.setString(key, value);
      } else if (value is List<String>) {
        await prefs.setStringList(key, value);
      }
    }
    if (journal != null) await prefs.setString(_restoreJournalKey, journal);
  }

  /// Only explicitly reviewed, device-independent settings may cross devices.
  /// Unknown future preference keys are excluded by default until they are
  /// deliberately classified here. Progress/learning state has its own
  /// separate consent-controlled payload above.
  static const Set<String> _portablePreferenceKeys = {
    'dj_mode_enabled',
    'crossfade_enabled',
    'library_restricted_song_ids',
    'library_sort_by',
    'library_filter_by',
    'library_auto_scan',
    'library_min_duration_ms',
    // Appearance and playback preferences are portable; OS permissions,
    // media URIs and device-specific hardware state are intentionally excluded.
    'isDarkMode',
    'useSystemTheme',
    'pureBlack',
    'dj_mode_beat_align',
    'dj_mode_tempo_match',
    'dj_mode_harmonic_mix',
    'dj_mode_max_stretch_percent',
    'dj_mode_analyze_idle',
    'dj_mode_transition_sfx',
    'dj_mode_aggressiveness',
    // Keep split controls portable when restoring backups created by newer builds.
    'dj_mode_mixing_aggressiveness',
    'dj_mode_effects_aggressiveness',
    'dj_mode_min_confidence',
    'crossfade_duration',
    'crossfade_fade_type',
    'audio_focus_automation_enabled',
    'audio_focus_automation_level',
    'audio_focus_pause_resume_fade_enabled',
    'audio_leveling_enabled_v1',
    'audio_leveling_target_rms_dbfs_v1',
    'resonate_voice_feedback_enabled',
    'playback_speed',
    'playback_pitch',
    'playback_shuffle_enabled',
    'playback_queue_order_locked',
    'playback_repeat_mode',
    'normalization_enabled',
    'target_loudness',
    'audio_viz_enabled',
    'audio_viz_type',
    'audio_viz_sensitivity',
    'audio_viz_smoothing',
    'audio_viz_waveform',
    'audio_viz_particles',
    'audio_viz_mirror',
    'audio_viz_bass',
    'audio_viz_orb_reactive',
    'audio_viz_smooth',
    'audio_viz_fps',
    'ask_resonate_selected_shape_v1',
  };

  static bool _isPortablePreference(String key) =>
      _portablePreferenceKeys.contains(key) &&
      !_progressPreferenceKeys.contains(key);

  static List<dynamic> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded : const [];
    } catch (_) {
      return const [];
    }
  }

  static String _encryptionContext(String relativePath) {
    final parts = relativePath.split('/');
    if (parts.length >= 3 && parts.first == 'Backups') {
      return parts.skip(2).join('/');
    }
    return relativePath;
  }

  static Future<void> _writeJson(
    String treeUri,
    String relativePath,
    Map<String, dynamic> document, {
    required String passphrase,
  }) async {
    final bytes = await compute<Map<String, Object?>, Uint8List>(
      _encryptBackupPayloadInBackground,
      <String, Object?>{
        'document': document,
        'passphrase': passphrase,
        'context': _encryptionContext(relativePath),
      },
      debugLabel: 'Resonate backup encryption',
    );
    await _writeBytes(treeUri, relativePath, bytes, mimeType: 'application/json');
  }

  static Future<void> _writePlainJson(
    String treeUri,
    String relativePath,
    Map<String, dynamic> document,
  ) async {
    final bytes = Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(document)),
    );
    await _writeBytes(treeUri, relativePath, bytes, mimeType: 'application/json');
  }

  static Future<void> _writeBytes(
    String treeUri,
    String relativePath,
    Uint8List bytes, {
    required String mimeType,
  }) async {
    final written = await _channel.invokeMethod<bool>('writeBackupFile', {
      'treeUri': treeUri,
      'relativePath': relativePath,
      'mimeType': mimeType,
      'bytes': bytes,
    });
    if (written != true) {
      throw StateError('Android did not confirm writing backup file $relativePath.');
    }
  }
}
