import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:resonate/dj_engine/core/dj_policy.dart';
import 'package:resonate/models/intelligence_mix.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/backup_change_tracker.dart';
import 'package:resonate/services/dj_mode_settings_store.dart';
import 'package:resonate/services/eq_lean_store.dart';
import 'package:resonate/services/dj_cue_point_store.dart';
import 'package:resonate/services/dj_transition_memory.dart';
import 'package:resonate/services/dj_transition_preset_store.dart';
import 'package:resonate/services/library_visibility_store.dart';
import 'package:resonate/services/intelligence_pattern_store.dart';
import 'package:resonate/services/companion_decision_log.dart';
import 'package:resonate/services/intelligence_mix_memory.dart';
import 'package:resonate/services/intelligence_long_mix_memory.dart';
import 'package:resonate/services/intelligence_seek_memory.dart';
import 'package:resonate/services/queue_snapshot_store.dart';
import 'package:resonate/services/intelligence_mix_settings_store.dart';
import 'package:resonate/services/intelligence_settings_store.dart';

void main() {
  var changeCount = 0;
  var progressChangeCount = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    changeCount = 0;
    progressChangeCount = 0;
    BackupChangeTracker.register(
      () => changeCount++,
      onProgressChanged: () => progressChangeCount++,
    );
  });

  tearDown(() {
    BackupChangeTracker.register(() {});
  });

  test('every DJ mode preference setter marks persisted state dirty', () async {
    await DjModeSettingsStore.setEnabled(true);
    await DjModeSettingsStore.setBeatAlign(false);
    await DjModeSettingsStore.setTempoMatch(true);
    await DjModeSettingsStore.setHarmonicMix(true);
    await DjModeSettingsStore.setMaxStretchPercent(5);
    await DjModeSettingsStore.setAnalyzeIdle(true);
    await DjModeSettingsStore.setTransitionSfx(false);
    await DjModeSettingsStore.setAggressiveness(DjAggressiveness.musical);
    await DjModeSettingsStore.setMinConfidence(0.55);

    expect(changeCount, 9);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('dj_mode_enabled'), isTrue);
    expect(prefs.getBool('dj_mode_beat_align'), isFalse);
    expect(prefs.getBool('dj_mode_tempo_match'), isTrue);
    expect(prefs.getBool('dj_mode_harmonic_mix'), isTrue);
    expect(prefs.getInt('dj_mode_max_stretch_percent'), 5);
    expect(prefs.getBool('dj_mode_analyze_idle'), isTrue);
    expect(prefs.getBool('dj_mode_transition_sfx'), isFalse);
    expect(prefs.getString('dj_mode_aggressiveness'), 'musical');
    expect(prefs.getInt('dj_mode_min_confidence'), 55);
  });

  test('Intelligence imports and resets notify the backup tracker', () async {
    await IntelligenceSettingsStore.importSettings({
      'settings': {
        'exploration': 72,
        'confidenceThreshold': 0.7,
        'automaticQueue': false,
      },
    });
    expect(changeCount, 1);

    await IntelligenceSettingsStore.reset();
    expect(changeCount, 2);
  });

  test('mix setting resets notify the backup tracker', () async {
    await IntelligenceMixSettingsStore.setTargetMinutes(75);
    expect(changeCount, 1);

    await IntelligenceMixSettingsStore.reset();
    expect(changeCount, 2);
  });

  test('DJ and Intelligence learning stores notify the backup tracker', () async {
    await EqLeanStore.rememberSong('song-1', 'Warm');
    await DjCuePointStore().saveAll({
      'song-1': [const Duration(seconds: 12), null, null, null],
    });
    await DjTransitionMemory.recordOutcome(
      fromId: 'song-1',
      toId: 'song-2',
      strategy: 'phrase',
      successful: true,
    );
    await DjTransitionPresetStore.save(const DjTransitionPreset(
      outgoingSongId: 'song-1',
      incomingSongId: 'song-2',
      outgoingCueMs: 12000,
      incomingCueMs: 4000,
      durationMs: 6000,
    ));
    await LibraryVisibilityStore.instance.setRestrictedSongIds({'song-1'});
    await IntelligencePatternStore.record(
      time: DateTime.utc(2026, 12, 1, 9),
      songId: 'song-1',
      artist: 'artist',
      completed: true,
      completionRatio: 1,
    );
    await CompanionDecisionLog.record(
      source: 'autopilot',
      action: 'queue',
      detail: 'selected next track',
      songId: 'song-2',
    );

    expect(changeCount, 1); // Library visibility is a portable setting.
    expect(progressChangeCount, 6); // Learned EQ, DJ cues/memory, and Intelligence history.
  });


  test('tracker dispatches settings and progress changes to separate handlers', () {
    BackupChangeTracker.changed();
    BackupChangeTracker.changed(progress: true);
    expect(changeCount, 1);
    expect(progressChangeCount, 1);
  });


  test('queue, mix lineage, long-form and seek memories are progress data', () async {
    final song = Song(
      id: 'song-memory',
      title: 'Memory track',
      artist: 'Artist',
      album: 'Album',
      filePath: '/memory.mp3',
      duration: const Duration(minutes: 4),
      dateAdded: DateTime.utc(2026, 12, 1),
    );

    await QueueSnapshotStore().save([song], 0);
    await IntelligenceSeekMemory().record(
      songId: song.id,
      fromMs: 90000,
      toMs: 20000,
    );
    await IntelligenceMixMemory().remember(IntelligenceMix(
      id: 'mix-1',
      title: 'Evening mix',
      description: 'A saved generated mix',
      songs: [song],
      targetDuration: const Duration(minutes: 30),
      createdAt: DateTime.utc(2026, 12, 1),
      reason: 'test',
    ));
    await IntelligenceLongMixMemory().remember(IntelligenceMixAnalysis(
      source: song,
      observations: 4,
      averageCompletion: 0.8,
      preferredCoverage: 0.6,
      preferredSegments: const [
        IntelligenceMixSegment(
          startMs: 20000,
          endMs: 60000,
          listens: 3,
          preference: 0.9,
        ),
      ],
    ));

    expect(changeCount, 0);
    expect(progressChangeCount, 4);
  });

}
