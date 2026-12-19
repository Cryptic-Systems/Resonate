import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:resonate/services/resonate_backup_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:resonate/services/resonate_backup_service.dart';
import 'package:resonate/models/dsp_settings.dart';
import 'package:resonate/models/resonate_sound_profile.dart';
import 'package:resonate/playback/queue_store.dart';
import 'package:resonate/services/backup_change_tracker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const channel = MethodChannel('com.aetherion.resonate/media_store');
  final writtenFiles = <String, Uint8List>{};
  final backupDocuments = <String, Map<String, dynamic>>{};
  final nativeCalls = <String>[];
  var nativeRestoreResult = true;
  var revokeConsentOnNextWrite = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      ResonateBackupService.consentKey: true,
      ResonateBackupService.progressConsentKey: false,
      ResonateBackupService.folderKey: 'content://test/backup-tree',
      'dj_mode_enabled': true,
      'crossfade_enabled': true,
      'library_restricted_song_ids': <String>['song-1', 'song-3'],
      'library_sort_by': 'title',
      'library_filter_by': 'all',
      'library_auto_scan': true,
      'library_min_duration_ms': 30000,
      'isDarkMode': true,
      'useSystemTheme': false,
      'pureBlack': true,
      'dj_mode_beat_align': false,
      'dj_mode_tempo_match': true,
      'dj_mode_harmonic_mix': true,
      'dj_mode_max_stretch_percent': 5,
      'dj_mode_analyze_idle': true,
      'dj_mode_transition_sfx': false,
      'dj_mode_aggressiveness': 'balanced',
      'dj_mode_min_confidence': 45,
      'crossfade_duration': 4500.0,
      'crossfade_fade_type': 'ease_in_out',
      'audio_focus_automation_enabled': true,
      'audio_focus_automation_level': 3,
      'audio_focus_pause_resume_fade_enabled': false,
      'audio_leveling_enabled_v1': true,
      'audio_leveling_target_rms_dbfs_v1': -18.0,
      'resonate_voice_feedback_enabled': false,
      'playback_speed': 1.15,
      'playback_pitch': 0.95,
      'normalization_enabled': true,
      'target_loudness': -16.0,
      'audio_viz_enabled': true,
      'audio_viz_type': 'waveform',
      'audio_viz_sensitivity': 0.7,
      'audio_viz_smoothing': 0.6,
      'audio_viz_waveform': true,
      'audio_viz_particles': true,
      'audio_viz_mirror': true,
      'audio_viz_bass': false,
      'audio_viz_orb_reactive': true,
      'audio_viz_smooth': false,
      'audio_viz_fps': 30.0,
      'ask_resonate_selected_shape_v1': 'orbital',
      'future_unknown_preference': 'must-not-leak',
      'new_diagnostics_flag': true,
      'media_library_folder_uri': 'content://private/music',
      'last_permission_check': '2026-12-02T10:00:00Z',
      'diagnostics_upload_token': 'device-secret',
      'last_backup_path': '/private/device/path',
      'eq_lean_song_v1': '{"song-1":"Warm"}',
      'eq_lean_artist_v1': '{"artist":"Warm"}',
      'resonate_dj_hot_cues_v2': '{"song-1":[12000,null,null,null]}',
      'resonate_dj_cue_points_v1': '{"song-1":12000}',
      'dj_transition_memory_v2': '{"song-1>song-2":{"ok":1}}',
      'dj_transition_memory_v1': '{"song-1>song-2":{"ok":1}}',
      'dj_transition_pair_presets_v1': '{"pair":{"durationMs":6000}}',
      'intelligence_listening_patterns_v1': '{"1_3":{"events":4}}',
      'intelligence_pattern_learned_events_v1': '["event-1"]',
      'intelligence_listening_states_v1': '{"total_events":4}',
      'companion_decision_log_v1': <String>['{"action":"queue"}'],
      'intelligence_feedback': '{"song-1":1}',
      'intelligence_avoided_artists': <String>['artist'],
      'intelligence_generated_mix_memory_v1': <String>['{"id":"mix-1"}'],
      'intelligence_long_mix_memory_v1': <String>['{"songId":"song-1"}'],
      'intelligence_seek_memory_v1': <String>['song-1|10000|2000'],
      'playback_queue_song_ids': <String>['song-1', 'song-2'],
      'playback_queue_index': 1,
      'playback_resume_position_ms': 42000,
      'playback_resume_song_id': 'song-2',
      'playback_resume_map_v1': '{"song-2":42000}',
      'playback_shuffle_enabled': true,
      'playback_queue_order_locked': false,
      'playback_repeat_mode': 'all',
      'last_queue_song_ids': <String>['legacy-song'],
      'last_queue_index': 1,
      'last_queue_saved_at': '2026-12-01T12:00:00Z',
    });
    writtenFiles.clear();
    backupDocuments.clear();
    nativeCalls.clear();
    nativeRestoreResult = true;
    revokeConsentOnNextWrite = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : <String, dynamic>{};
      nativeCalls.add(call.method);
      switch (call.method) {
        case 'getBackupPassphrase':
          return 'correct horse battery staple';
        case 'setWeeklyBackupSchedule':
          return true;
        case 'listBackupSnapshots':
          return [
            {
              'name': 'resonate_backup_existing',
              'createdAt': 1796200000000,
              'hasProgress': false,
              'encrypted': true,
              'reason': 'manual',
            },
          ];
        case 'readBackupJson':
          final path = args['relativePath'] as String;
          final document = backupDocuments[path];
          if (document == null) throw PlatformException(code: 'MISSING', message: path);
          return Uint8List.fromList(utf8.encode(jsonEncode(document)));
        case 'writeBackupFile':
          writtenFiles[args['relativePath'] as String] =
              Uint8List.fromList(args['bytes'] as Uint8List);
          if (revokeConsentOnNextWrite) {
            revokeConsentOnNextWrite = false;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setBool(ResonateBackupService.consentKey, false);
            await prefs.setString('resonate_backup_consent_revision_v1', '999999999');
          }
          return true;
        case 'discardBackupSnapshot':
          return true;
        case 'publishBackupSnapshot':
          return args['snapshotName'] as String;
        case 'pruneBackupSnapshots':
          return 0;
        case 'recoverInterruptedBackupDatabaseRestore':
        case 'finalizeBackupDatabaseRestore':
          return nativeRestoreResult;
        default:
          throw MissingPluginException('Unexpected backup method: ${call.method}');
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('complete EQ export format validates DSP settings and custom libraries', () async {
    final profile = ResonateSoundProfile(
      id: 'custom:studio',
      name: 'Studio Custom',
      settings: DspSettings(
        preset: 'Studio Custom',
        preampDb: -3,
        parametricEqBands: const [
          ParametricEqBand(frequencyHz: 1000, gainDb: 2, q: 4.3),
        ],
      ),
    );
    final source = jsonEncode({
      'format': 'resonate_equalizer_settings',
      'version': 1,
      'dsp': DspSettings(preampDb: -3, limiterMode: 2).toJson(),
      'customPresets': [
        {
          'name': 'Warm Custom',
          'category': 'Custom',
          'gains': List<double>.filled(10, 1.0),
          'isCustom': true,
        },
      ],
      'customSoundProfiles': [profile.toJson()],
    });

    final imported = await ResonateBackupService.importEqualizerJson(source);
    final dsp = imported['dsp'] as DspSettings;
    expect(dsp.preampDb, -3);
    expect(dsp.limiterMode, 2);
    expect(imported['customPresets'], hasLength(1));
    final profiles = imported['customSoundProfiles'] as List<ResonateSoundProfile>;
    expect(profiles, hasLength(1));
    expect(profiles.single.name, 'Studio Custom');
  });

  test('standalone DSP settings JSON imports without a complete EQ bundle', () async {
    final source = jsonEncode(
      DspSettings(preampDb: -2.5, limiterMode: 2).toJson(),
    );

    final imported = await ResonateBackupService.importEqualizerJson(source);
    final dsp = imported['dsp'] as DspSettings;
    expect(dsp.preampDb, -2.5);
    expect(dsp.limiterMode, 2);
    expect(imported['customPresets'], isEmpty);
    expect(imported['customSoundProfiles'], isEmpty);
  });

  test('encrypted recovery EQ payload imports with its authenticated file context', () async {
    final document = {
      'format': 'resonate_equalizer_backup',
      'version': 1,
      'dsp': DspSettings(preampDb: -1.5).toJson(),
      'customPresets': <dynamic>[],
      'customSoundProfiles': <dynamic>[],
    };
    final envelope = await ResonateBackupCrypto.encrypt(
      utf8.encode(jsonEncode(document)),
      passphrase: 'correct horse battery staple',
      context: 'Equalizer/equalizer.json',
    );

    final imported = await ResonateBackupService.importEqualizerJson(
      jsonEncode(envelope),
    );
    expect((imported['dsp'] as DspSettings).preampDb, -1.5);
  });

  test('complete EQ import rejects malformed custom preset data before applying', () async {
    final source = jsonEncode({
      'format': 'resonate_equalizer_settings',
      'version': 1,
      'dsp': DspSettings().toJson(),
      'customPresets': [
        {
          'name': 'Unsafe',
          'category': 'Custom',
          'gains': List<double>.filled(10, 20.0),
        },
      ],
      'customSoundProfiles': [],
    });

    await expectLater(
      ResonateBackupService.importEqualizerJson(source),
      throwsFormatException,
    );
  });

  test('automatic backup aborts if consent is revoked while files are being written', () async {
    revokeConsentOnNextWrite = true;

    await expectLater(
      ResonateBackupService.maybeRunScheduledBackup(force: true),
      throwsA(isA<StateError>()),
    );

    expect(nativeCalls, contains('discardBackupSnapshot'));
    expect(nativeCalls, isNot(contains('publishBackupSnapshot')),
        reason: 'A snapshot must not be published after automatic consent is revoked mid-run.');
  });

  test('consent toggles persist and schedule without waiting for a snapshot write', () async {
    final prefs = await SharedPreferences.getInstance();

    await ResonateBackupService.setConsent(
      enabled: true,
      includeProgress: true,
    );

    expect(prefs.getBool(ResonateBackupService.consentKey), isTrue);
    expect(prefs.getBool(ResonateBackupService.progressConsentKey), isTrue);
    expect(nativeCalls, contains('setWeeklyBackupSchedule'));
    expect(nativeCalls, isNot(contains('writeBackupFile')),
        reason: 'A switch update must not wait for expensive snapshot creation.');
  });

  test('snapshot discovery refreshes and retains a process cache', () async {
    final snapshots = await ResonateBackupService.listSnapshots();

    expect(snapshots, hasLength(1));
    expect(snapshots.single['name'], 'resonate_backup_existing');
    expect(ResonateBackupService.cachedSnapshots, hasLength(1));
    expect(ResonateBackupService.cachedSnapshots.single['encrypted'], isTrue);
  });

  test('restore rejects invalid Intelligence documents before writing a safety snapshot', () async {
    backupDocuments.addAll({
      'manifest.json': {
        'format': 'resonate_recovery_backup',
        'schemaVersion': 1,
        'includesProgress': false,
      },
      'Settings/general_settings.json': {
        'format': 'resonate_general_settings',
        'version': 1,
        'settings': <String, dynamic>{},
      },
      'Equalizer/equalizer.json': {
        'format': 'resonate_equalizer_backup',
        'version': 1,
        'dsp': <String, dynamic>{},
      },
      'Intelligence/intelligence_settings.json': {
        'format': 'unknown_intelligence_document',
        'version': 1,
        'settings': <String, dynamic>{},
      },
    });

    await expectLater(
      ResonateBackupService.restoreSnapshot('snapshot', includeProgress: false),
      throwsA(isA<FormatException>()),
    );
    expect(writtenFiles, isEmpty,
        reason: 'Invalid backup data must be rejected before the pre-restore snapshot or live settings are touched.');
  });

  test('encrypted manifest rejects plaintext payload substitution', () async {
    final manifest = <String, dynamic>{
      'format': 'resonate_recovery_backup',
      'encryption': 'AES-256-GCM',
      'schemaVersion': 1,
      'includesProgress': false,
    };
    final authenticatedManifest = await ResonateBackupCrypto.encrypt(
      utf8.encode(jsonEncode(manifest)),
      passphrase: 'correct horse battery staple',
      context: 'manifest.auth.json',
    );
    backupDocuments.addAll({
      'manifest.json': manifest,
      'manifest.auth.json': authenticatedManifest,
      'Settings/general_settings.json': {
        'format': 'resonate_general_settings',
        'version': 1,
        'settings': <String, dynamic>{},
      },
      'Equalizer/equalizer.json': {
        'format': 'resonate_equalizer_backup',
        'version': 1,
        'dsp': <String, dynamic>{},
      },
      'Intelligence/intelligence_settings.json': {
        'format': 'resonate_intelligence_settings',
        'version': 1,
        'settings': <String, dynamic>{},
      },
    });

    await expectLater(
      ResonateBackupService.restoreSnapshot('snapshot', includeProgress: false),
      throwsA(isA<FormatException>()),
    );
    expect(
      writtenFiles,
      isEmpty,
      reason: 'A plaintext substitution must be rejected before a safety snapshot or live state changes.',
    );
  });

  test('encrypted manifest authentication rejects metadata tampering', () async {
    final authenticatedManifest = <String, dynamic>{
      'format': 'resonate_recovery_backup',
      'encryption': 'AES-256-GCM',
      'schemaVersion': 1,
      'includesProgress': false,
      'reason': 'manual',
    };
    final modifiedPlaintextManifest = <String, dynamic>{
      ...authenticatedManifest,
      'reason': 'weekly',
    };
    backupDocuments.addAll({
      'manifest.json': modifiedPlaintextManifest,
      'manifest.auth.json': await ResonateBackupCrypto.encrypt(
        utf8.encode(jsonEncode(authenticatedManifest)),
        passphrase: 'correct horse battery staple',
        context: 'manifest.auth.json',
      ),
    });

    await expectLater(
      ResonateBackupService.restoreSnapshot('snapshot', includeProgress: false),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('manifest authentication failed'),
        ),
      ),
    );
    expect(
      writtenFiles,
      isEmpty,
      reason: 'Modified manifest metadata must be rejected before a safety snapshot or live state changes.',
    );
  });

  test('interrupted applying restore rolls back database and preferences', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dj_mode_enabled', true);
    await prefs.setString('resonate_restore_journal_v1', jsonEncode({
      'phase': 'applying',
      'preferences': {
        'dj_mode_enabled': false,
        'crossfade_enabled': false,
        'restored_test_value': 'before-restore',
        'last_queue_index': 2,
      },
    }));

    await ResonateBackupService.recoverInterruptedRestore();

    expect(nativeCalls, contains('recoverInterruptedBackupDatabaseRestore'));
    expect(nativeCalls, isNot(contains('finalizeBackupDatabaseRestore')));
    expect(prefs.getBool('dj_mode_enabled'), isFalse);
    expect(prefs.getBool('crossfade_enabled'), isFalse);
    expect(prefs.getString('restored_test_value'), 'before-restore');
    expect(prefs.getInt('last_queue_index'), 2);
    expect(prefs.getString('resonate_restore_journal_v1'), isNull);
  });

  test('committed restore finalizes database cleanup without reverting preferences', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dj_mode_enabled', true);
    await prefs.setString('resonate_restore_journal_v1', jsonEncode({
      'phase': 'committed',
      'preferences': {'dj_mode_enabled': false},
    }));

    await ResonateBackupService.recoverInterruptedRestore();

    expect(nativeCalls, contains('finalizeBackupDatabaseRestore'));
    expect(nativeCalls, isNot(contains('recoverInterruptedBackupDatabaseRestore')));
    expect(prefs.getBool('dj_mode_enabled'), isTrue);
    expect(prefs.getString('resonate_restore_journal_v1'), isNull);
  });

  test('applying recovery preserves journal and preferences when native rollback fails', () async {
    final prefs = await SharedPreferences.getInstance();
    const journal = '{"phase":"applying","preferences":{"dj_mode_enabled":false}}';
    await prefs.setBool('dj_mode_enabled', true);
    await prefs.setString('resonate_restore_journal_v1', journal);
    nativeRestoreResult = false;

    await expectLater(
      ResonateBackupService.recoverInterruptedRestore(),
      throwsA(isA<StateError>()),
    );

    expect(prefs.getBool('dj_mode_enabled'), isTrue);
    expect(prefs.getString('resonate_restore_journal_v1'), journal);
  });

  test('committed recovery preserves journal when native finalization fails', () async {
    final prefs = await SharedPreferences.getInstance();
    const journal = '{"phase":"committed","preferences":{"dj_mode_enabled":false}}';
    await prefs.setBool('dj_mode_enabled', true);
    await prefs.setString('resonate_restore_journal_v1', journal);
    nativeRestoreResult = false;

    await expectLater(
      ResonateBackupService.recoverInterruptedRestore(),
      throwsA(isA<StateError>()),
    );

    expect(prefs.getBool('dj_mode_enabled'), isTrue);
    expect(prefs.getString('resonate_restore_journal_v1'), journal);
  });

  test('post-commit restore failure preserves the committed journal for startup recovery', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dj_mode_enabled', true);
    backupDocuments.addAll({
      'manifest.json': {
        'format': 'resonate_recovery_backup',
        'schemaVersion': 1,
        'includesProgress': false,
      },
      'Settings/general_settings.json': {
        'format': 'resonate_general_settings',
        'version': 1,
        'settings': {'dj_mode_enabled': false},
      },
      'Equalizer/equalizer.json': {
        'format': 'resonate_equalizer_backup',
        'version': 1,
        'dsp': <String, dynamic>{'version': 7},
        'customPresets': <dynamic>[],
        'customSoundProfiles': <dynamic>[],
      },
      'Intelligence/intelligence_settings.json': {
        'format': 'resonate_intelligence_settings',
        'version': 1,
        'settings': <String, dynamic>{},
      },
    });

    await expectLater(
      ResonateBackupService.restoreSnapshot(
        'snapshot',
        includeProgress: false,
        onProgress: (stage) {
          if (stage == 'Finalizing restored settings…') {
            throw StateError('simulated post-commit cleanup failure');
          }
        },
      ),
      throwsA(isA<RestoreCommittedException>()),
    );

    final journal = jsonDecode(
      prefs.getString('resonate_restore_journal_v1')!,
    ) as Map<String, dynamic>;
    expect(journal['phase'], 'committed');
    expect(prefs.getBool('dj_mode_enabled'), isFalse,
        reason: 'A committed restore must not revert to pre-restore preferences.');
  });

  test('settings-only restore preserves installation-specific preferences', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('media_library_folder_uri', 'content://this-device/music');
    await prefs.setString('resonate_backup_tree_uri_v1', 'content://this-device/backups');
    await prefs.setBool('resonate_backup_consent_v1', true);
    await prefs.setString('last_permission_check', 'this-device-permission-state');
    await prefs.setString('dj_mode_enabled', 'old-value');

    backupDocuments.addAll({
      'manifest.json': {
        'format': 'resonate_recovery_backup',
        'schemaVersion': 1,
        'includesProgress': false,
      },
      'Settings/general_settings.json': {
        'format': 'resonate_general_settings',
        'version': 1,
        'settings': {
          'dj_mode_enabled': false,
          'crossfade_enabled': false,
          'isDarkMode': true,
          'useSystemTheme': false,
          'pureBlack': true,
          'dj_mode_tempo_match': true,
          'dj_mode_max_stretch_percent': 5,
          'crossfade_duration': 5000.0,
          'audio_focus_automation_level': 3,
          'audio_leveling_enabled_v1': true,
          'playback_speed': 1.25,
          'audio_viz_type': 'waveform',
          'ask_resonate_selected_shape_v1': 'orbital',
          'media_library_folder_uri': 'content://other-device/music',
          'resonate_backup_tree_uri_v1': 'content://other-device/backups',
          'resonate_backup_consent_v1': false,
          'last_permission_check': 'other-device-permission-state',
        },
      },
      'Equalizer/equalizer.json': {
        'format': 'resonate_equalizer_backup',
        'version': 1,
        'dsp': <String, dynamic>{'version': 7},
        'customPresets': <dynamic>[],
        'customSoundProfiles': <dynamic>[],
      },
      'Intelligence/intelligence_settings.json': {
        'format': 'resonate_intelligence_settings',
        'version': 1,
        'settings': <String, dynamic>{},
      },
    });

    await ResonateBackupService.restoreSnapshot('snapshot', includeProgress: false);

    expect(prefs.getBool('dj_mode_enabled'), isFalse);
    expect(prefs.getBool('crossfade_enabled'), isFalse);
    expect(prefs.getBool('isDarkMode'), isTrue);
    expect(prefs.getBool('useSystemTheme'), isFalse);
    expect(prefs.getBool('pureBlack'), isTrue);
    expect(prefs.getBool('dj_mode_tempo_match'), isTrue);
    expect(prefs.getInt('dj_mode_max_stretch_percent'), 5);
    expect(prefs.getDouble('crossfade_duration'), 5000.0);
    expect(prefs.getInt('audio_focus_automation_level'), 3);
    expect(prefs.getBool('audio_leveling_enabled_v1'), isTrue);
    expect(prefs.getDouble('playback_speed'), 1.25);
    expect(prefs.getString('audio_viz_type'), 'waveform');
    expect(prefs.getString('ask_resonate_selected_shape_v1'), 'orbital');
    expect(prefs.getString('media_library_folder_uri'), 'content://this-device/music');
    expect(prefs.getString('resonate_backup_tree_uri_v1'), 'content://this-device/backups');
    expect(prefs.getBool('resonate_backup_consent_v1'), isTrue);
    expect(prefs.getString('last_permission_check'), 'this-device-permission-state');
    expect(nativeCalls, isNot(contains('restoreBackupDatabase')));
  });

  test('persisting the current playback queue schedules a progress backup', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(QueueStore.savedQueueIdsKey, ['song-1']);
    await prefs.setInt(QueueStore.savedQueueIndexKey, 0);
    var progressChanges = 0;
    BackupChangeTracker.register(() {}, onProgressChanged: () {
      progressChanges++;
    });

    await QueueStore().persist();

    expect(prefs.getStringList(QueueStore.savedQueueIdsKey), isNull);
    expect(prefs.getInt(QueueStore.savedQueueIndexKey), isNull);
    expect(progressChanges, 1);
  });

  test('settings-only backup excludes all learned progress preferences', () async {
    await ResonateBackupService.createBackupNow();

    final snapshotPath = writtenFiles.keys.firstWhere(
      (path) => path.startsWith('Backups/.') &&
          path.endsWith('/Settings/general_settings.json'),
    );
    final envelope = jsonDecode(utf8.decode(writtenFiles[snapshotPath]!))
        as Map<String, dynamic>;
    final plaintext = await ResonateBackupCrypto.decrypt(
      envelope,
      passphrase: 'correct horse battery staple',
      context: 'Settings/general_settings.json',
    );
    final document = jsonDecode(utf8.decode(plaintext)) as Map<String, dynamic>;
    final settings = document['settings'] as Map<String, dynamic>;

    expect(settings['dj_mode_enabled'], isTrue);
    expect(settings['crossfade_enabled'], isTrue);
    expect(settings['playback_shuffle_enabled'], isTrue);
    expect(settings['playback_queue_order_locked'], isFalse);
    expect(settings['playback_repeat_mode'], 'all');
    expect(settings['library_restricted_song_ids'], ['song-1', 'song-3'],
        reason: 'User-selected library visibility is portable configuration.');
    expect(settings['library_sort_by'], 'title');
    expect(settings['library_filter_by'], 'all');
    expect(settings['library_auto_scan'], isTrue);
    expect(settings['library_min_duration_ms'], 30000);
    expect(settings['isDarkMode'], isTrue);
    expect(settings['useSystemTheme'], isFalse);
    expect(settings['pureBlack'], isTrue);
    expect(settings['dj_mode_beat_align'], isFalse);
    expect(settings['dj_mode_tempo_match'], isTrue);
    expect(settings['dj_mode_harmonic_mix'], isTrue);
    expect(settings['dj_mode_max_stretch_percent'], 5);
    expect(settings['dj_mode_analyze_idle'], isTrue);
    expect(settings['dj_mode_transition_sfx'], isFalse);
    expect(settings['dj_mode_aggressiveness'], 'balanced');
    expect(settings['dj_mode_min_confidence'], 45);
    expect(settings['crossfade_duration'], 4500.0);
    expect(settings['crossfade_fade_type'], 'ease_in_out');
    expect(settings['audio_focus_automation_enabled'], isTrue);
    expect(settings['audio_focus_automation_level'], 3);
    expect(settings['audio_focus_pause_resume_fade_enabled'], isFalse);
    expect(settings['audio_leveling_enabled_v1'], isTrue);
    expect(settings['audio_leveling_target_rms_dbfs_v1'], -18.0);
    expect(settings['resonate_voice_feedback_enabled'], isFalse);
    expect(settings['playback_speed'], 1.15);
    expect(settings['playback_pitch'], 0.95);
    expect(settings['normalization_enabled'], isTrue);
    expect(settings['target_loudness'], -16.0);
    expect(settings['audio_viz_type'], 'waveform');
    expect(settings['audio_viz_fps'], 30.0);
    expect(settings['ask_resonate_selected_shape_v1'], 'orbital');
    expect(settings, isNot(contains('future_unknown_preference')),
        reason: 'Unreviewed preference keys must be excluded by default.');
    expect(settings, isNot(contains('new_diagnostics_flag')),
        reason: 'Unknown future keys must never be assumed portable.');
    for (final key in const [
      'resonate_backup_tree_uri_v1',
      'resonate_backup_consent_v1',
      'resonate_backup_progress_consent_v1',
      'media_library_folder_uri',
      'last_permission_check',
      'diagnostics_upload_token',
      'last_backup_path',
    ]) {
      expect(settings, isNot(contains(key)),
          reason: '$key is installation-specific or sensitive and must never migrate.');
    }
    for (final key in const [
      'eq_lean_song_v1',
      'eq_lean_artist_v1',
      'resonate_dj_hot_cues_v2',
      'resonate_dj_cue_points_v1',
      'dj_transition_memory_v2',
      'dj_transition_memory_v1',
      'dj_transition_pair_presets_v1',
      'intelligence_listening_patterns_v1',
      'intelligence_pattern_learned_events_v1',
      'intelligence_listening_states_v1',
      'companion_decision_log_v1',
      'intelligence_feedback',
      'intelligence_avoided_artists',
      'intelligence_generated_mix_memory_v1',
      'intelligence_long_mix_memory_v1',
      'intelligence_seek_memory_v1',
      'playback_queue_song_ids',
      'playback_queue_index',
      'playback_resume_position_ms',
      'playback_resume_song_id',
      'playback_resume_map_v1',
      'last_queue_song_ids',
      'last_queue_index',
      'last_queue_saved_at',
    ]) {
      expect(settings, isNot(contains(key)), reason: '$key must require progress consent');
    }

    expect(
      writtenFiles.keys.any((path) => path.contains('/Progress/')),
      isFalse,
    );
    expect(
      writtenFiles.containsKey('Intelligence/intelligence_memory.json'),
      isFalse,
    );
  });
}
