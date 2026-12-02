import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:resonate/dj_engine/core/dj_policy.dart';
import 'package:resonate/services/backup_change_tracker.dart';
import 'package:resonate/services/dj_mode_settings_store.dart';
import 'package:resonate/services/eq_lean_store.dart';
import 'package:resonate/services/dj_cue_point_store.dart';
import 'package:resonate/services/dj_transition_memory.dart';
import 'package:resonate/services/dj_transition_preset_store.dart';
import 'package:resonate/services/library_visibility_store.dart';
import 'package:resonate/services/intelligence_pattern_store.dart';
import 'package:resonate/services/companion_decision_log.dart';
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

}
