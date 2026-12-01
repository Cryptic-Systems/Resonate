import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/dsp_settings.dart';
import 'database_helper.dart';
import 'intelligence_mix_settings_store.dart';
import 'intelligence_settings_store.dart';

/// Local-first recovery snapshots written to a user-selected Documents folder.
///
/// The selected folder is granted through Android's Storage Access Framework,
/// so files remain outside app-private storage and survive app removal.
class ResonateBackupService {
  ResonateBackupService._();

  static const _channel = MethodChannel('com.aetherion.resonate/media_store');
  static const consentKey = 'resonate_backup_consent_v1';
  static const progressConsentKey = 'resonate_backup_progress_consent_v1';
  static const folderKey = 'resonate_backup_tree_uri_v1';
  static const lastBackupKey = 'resonate_backup_last_success_v1';
  static const lastChangeKey = 'resonate_backup_last_change_v1';
  static const schemaVersion = 1;
  static Timer? _changeDebounce;
  static Future<void> _writeQueue = Future<void>.value();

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

  /// Uses the Android document-tree picker. The user should select Documents;
  /// Resonate creates and owns only its Resonate child folder.
  static Future<String?> chooseDocumentsFolder() async {
    final selected = await _channel.invokeMapMethod<String, dynamic>('pickBackupFolder');
    final uri = selected?['uri']?.toString();
    if (uri == null || uri.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(folderKey, uri);
    if (prefs.getBool(consentKey) == true) {
      await _scheduleWeeklyBackup(true, uri, prefs.getBool(progressConsentKey) == true);
    }
    return selected?['name']?.toString() ?? 'Selected folder';
  }

  static Future<void> setConsent({
    required bool enabled,
    required bool includeProgress,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(consentKey, enabled);
    await prefs.setBool(progressConsentKey, enabled && includeProgress);
    final treeUri = prefs.getString(folderKey) ?? '';
    await _scheduleWeeklyBackup(enabled, treeUri, enabled && includeProgress);
    if (!enabled) {
      _changeDebounce?.cancel();
      return;
    }
    await maybeRunScheduledBackup(force: true);
  }

  static Future<void> _scheduleWeeklyBackup(
    bool enabled,
    String treeUri,
    bool includeProgress,
  ) async {
    await _channel.invokeMethod<bool>('setWeeklyBackupSchedule', {
      'enabled': enabled,
      'treeUri': treeUri,
      'includeProgress': includeProgress,
    });
  }

  /// Call after durable user-setting changes. Bursts of slider/toggle writes
  /// collapse into one snapshot instead of repeatedly writing flash storage.
  static void settingsChanged() {
    _changeDebounce?.cancel();
    _changeDebounce = Timer(const Duration(seconds: 12), () {
      _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(lastChangeKey, DateTime.now().toUtc().toIso8601String());
        if (prefs.getBool(consentKey) != true) return;
        await _createBackup(reason: 'settings_changed');
      });
    });
  }

  /// Weekly cadence is checked whenever Resonate is opened/resumed. Android
  /// may defer work while the app is force-stopped or the device is idle.
  static Future<void> maybeRunScheduledBackup({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(consentKey) != true) return;
    final last = DateTime.tryParse(prefs.getString(lastBackupKey) ?? '');
    final changed = DateTime.tryParse(prefs.getString(lastChangeKey) ?? '');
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
  static Future<String> exportEqualizerJson() async {
    final prefs = await SharedPreferences.getInstance();
    final document = <String, dynamic>{
      'format': 'resonate_equalizer_settings',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'dsp': (await DspSettings.load()).toJson(),
      'customPresets': _decodeList(prefs.getString('equalizer_custom_presets_v1')),
      'customSoundProfiles': _decodeList(prefs.getString('resonate_custom_sound_profiles_v1')),
    };
    return const JsonEncoder.withIndent('  ').convert(document);
  }

  static Future<void> createBackupNow() async {
    _writeQueue = _writeQueue.catchError((_) {}).then((_) => _createBackup(reason: 'manual'));
    await _writeQueue;
  }

  static Future<void> _createBackup({required String reason}) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(consentKey) != true) return;
    final treeUri = prefs.getString(folderKey);
    if (treeUri == null || treeUri.isEmpty) {
      throw StateError('Choose a Documents folder before creating backups.');
    }

    final now = DateTime.now().toUtc();
    final stamp = now.toIso8601String().replaceAll(':', '-').replaceAll('.', '-');
    final base = 'Resonate/Backups/resonate_backup_$stamp';
    final includeProgress = prefs.getBool(progressConsentKey) == true;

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
      'customPresets': _decodeList(prefs.getString('equalizer_custom_presets_v1')),
      'customSoundProfiles': _decodeList(prefs.getString('resonate_custom_sound_profiles_v1')),
    };
    final intelligence = await IntelligenceSettingsStore.exportSettings();
    intelligence['mix'] = {
      'targetMinutes': await IntelligenceMixSettingsStore.targetMinutes(),
      'longFormEnabled': await IntelligenceMixSettingsStore.longFormEnabled(),
      'minimumLongFormMinutes': await IntelligenceMixSettingsStore.minimumLongFormMinutes(),
      'replaySensitivity': await IntelligenceMixSettingsStore.replaySensitivity(),
      'autoEvolutionEnabled': await IntelligenceMixSettingsStore.autoEvolutionEnabled(),
    };
    intelligence['settings']['intelligenceEnabled'] =
        prefs.getBool('intelligence_enabled') ?? true;
    intelligence['settings']['autonomy'] =
        prefs.getInt('intelligence_autonomy') ?? 1;
    intelligence['settings']['autopilotGraduated'] =
        prefs.getBool('intelligence_autopilot_graduated') ?? false;

    final manifest = <String, dynamic>{
      'format': 'resonate_recovery_backup',
      'schemaVersion': schemaVersion,
      'createdAt': now.toIso8601String(),
      'reason': reason,
      'appVersion': '0.1.5+6',
      'includes': {
        'generalSettings': true,
        'equalizerAndDsp': true,
        'intelligenceSettings': true,
        'analysisProgressAndListeningHistory': includeProgress,
      },
      'restoreNote': 'Music files are not included. Track analysis reconnects when the original files are available again.',
    };

    // Write payloads first and manifest last. A manifest therefore means the
    // snapshot completed; an interrupted write cannot look like a good backup.
    await _writeJson(treeUri, '$base/Settings/general_settings.json', {
      'format': 'resonate_general_settings',
      'version': 1,
      'exportedAt': now.toIso8601String(),
      'settings': general,
    });
    await _writeJson(treeUri, '$base/Equalizer/equalizer.json', eq);
    await _writeJson(treeUri, '$base/Intelligence/intelligence_settings.json', intelligence);

    // Keep convenient, directly importable latest feature exports beside the
    // dated recovery snapshots, matching the user's requested folder layout.
    await _writeJson(treeUri, 'Resonate/Settings/general_settings.json', {
      'format': 'resonate_general_settings',
      'version': 1,
      'exportedAt': now.toIso8601String(),
      'settings': general,
    });
    await _writeJson(treeUri, 'Resonate/Equalizer/equalizer.json', eq);
    await _writeJson(treeUri, 'Resonate/Intelligence/intelligence_settings.json', intelligence);

    if (includeProgress) {
      await _writeProgressData(treeUri, base, prefs);
    }
    await _writeJson(treeUri, '$base/manifest.json', manifest);
    await prefs.setString(lastBackupKey, now.toIso8601String());
  }

  static Future<void> _writeProgressData(
    String treeUri,
    String base,
    SharedPreferences prefs,
  ) async {
    final db = await DatabaseHelper().database;
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final dbPath = p.join(await getDatabasesPath(), 'resonate.db');
    final dbFile = File(dbPath);
    if (await dbFile.exists()) {
      final bytes = await dbFile.readAsBytes();
      await _writeBytes(treeUri, '$base/Progress/resonate_library.db', bytes,
          mimeType: 'application/vnd.sqlite3');
    }

    final memory = <String, dynamic>{};
    for (final key in const [
      'intelligence_listening_patterns_v1',
      'intelligence_pattern_learned_events_v1',
      'intelligence_listening_states_v1',
      'companion_decision_log_v1',
    ]) {
      final value = prefs.get(key);
      if (value != null) memory[key] = value;
    }
    await _writeJson(treeUri, '$base/Progress/intelligence_memory.json', {
      'format': 'resonate_intelligence_memory',
      'version': 1,
      'memory': memory,
    });
  }

  static bool _isPortablePreference(String key) {
    final k = key.toLowerCase();
    if (k.startsWith('resonate_backup_')) return false;
    if (k.contains('path') || k.contains('uri') || k.contains('folder') ||
        k.contains('device') || k.contains('token') || k.contains('secret') ||
        k.contains('permission') || k.contains('diagnostic') ||
        k.contains('last_backup') || k.contains('consent')) return false;
    // The optional progress payload owns these privacy-sensitive keys.
    if (k.contains('listening_patterns') || k.contains('pattern_learned') ||
        k.contains('listening_states') || k.contains('decision_log')) return false;
    return true;
  }

  static List<dynamic> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded : const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _writeJson(
    String treeUri,
    String relativePath,
    Map<String, dynamic> document,
  ) async {
    final bytes = Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(document)));
    await _writeBytes(treeUri, relativePath, bytes, mimeType: 'application/json');
  }

  static Future<void> _writeBytes(
    String treeUri,
    String relativePath,
    Uint8List bytes, {
    required String mimeType,
  }) async {
    await _channel.invokeMethod<String>('writeBackupFile', {
      'treeUri': treeUri,
      'relativePath': relativePath,
      'mimeType': mimeType,
      'bytes': bytes,
    });
  }
}
