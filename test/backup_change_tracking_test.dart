import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:resonate/dj_engine/core/dj_policy.dart';
import 'package:resonate/services/backup_change_tracker.dart';
import 'package:resonate/services/dj_mode_settings_store.dart';
import 'package:resonate/services/intelligence_mix_settings_store.dart';
import 'package:resonate/services/intelligence_settings_store.dart';

void main() {
  var changeCount = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    changeCount = 0;
    BackupChangeTracker.register(() => changeCount++);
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
}
