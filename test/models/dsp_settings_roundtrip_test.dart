import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/dsp_settings.dart';

void main() {
  group('DspSettings advanced controls', () {
    test('versioned JSON round-trip preserves adaptive settings and manual limiter OFF', () {
      final original = DspSettings(
        limiterEnabled: false,
        limiterMode: 3,
        headroomBassWeight: 0.42,
        headroomPreampWeight: 0.18,
        headroomGainWeight: 0.40,
        autoPreampEnabled: true,
        autoPreampTargetDb: -1.25,
        autoVirtualBassEnabled: true,
        autoVirtualBassTarget: 0.63,
        silenceHygieneEnabled: true,
        silenceThresholdDb: -78,
        silenceHoldMs: 825,
        autoBassEnabled: true,
        autoBassTargetDb: 5.25,
        autoBassMarginDb: 1.75,
        autoBassFreqHz: 92,
        autoGainEnabled: true,
        autoGainTargetRmsDb: -16.5,
        autoGainBiasDb: 0.75,
        autoGainMaxBoostDb: 3.5,
        autoGainMaxCutDb: 8.5,
        autoGainWindowMs: 725,
      );

      final restored = DspSettings.fromJson(original.toJson());

      expect(restored.limiterEnabled, isFalse);
      expect(restored.limiterMode, 3);
      expect(restored.headroomBassWeight, 0.42);
      expect(restored.headroomPreampWeight, 0.18);
      expect(restored.headroomGainWeight, 0.40);
      expect(restored.autoPreampEnabled, isTrue);
      expect(restored.autoPreampTargetDb, -1.25);
      expect(restored.autoVirtualBassEnabled, isTrue);
      expect(restored.autoVirtualBassTarget, 0.63);
      expect(restored.silenceHygieneEnabled, isTrue);
      expect(restored.silenceThresholdDb, -78);
      expect(restored.silenceHoldMs, 825);
      expect(restored.autoBassEnabled, isTrue);
      expect(restored.autoBassTargetDb, 5.25);
      expect(restored.autoBassMarginDb, 1.75);
      expect(restored.autoBassFreqHz, 92);
      expect(restored.autoGainEnabled, isTrue);
      expect(restored.autoGainTargetRmsDb, -16.5);
      expect(restored.autoGainBiasDb, 0.75);
      expect(restored.autoGainMaxBoostDb, 3.5);
      expect(restored.autoGainMaxCutDb, 8.5);
      expect(restored.autoGainWindowMs, 725);
    });

    test('copyWith changes adaptive controls without changing limiter ownership', () {
      final original = DspSettings(limiterEnabled: false);
      final updated = original.copyWith(
        autoBassEnabled: true,
        autoGainEnabled: true,
        autoPreampEnabled: true,
      );

      expect(updated.autoBassEnabled, isTrue);
      expect(updated.autoGainEnabled, isTrue);
      expect(updated.autoPreampEnabled, isTrue);
      expect(updated.limiterEnabled, isFalse);
    });

    test('version 6 migration keeps manual limiter OFF and defaults new automation OFF', () {
      final migrated = DspSettings.fromJson({
        'version': 6,
        'limiterEnabled': false,
        'limiterMode': 2,
        'preampDb': -1.5,
      });

      expect(migrated.limiterEnabled, isFalse);
      expect(migrated.limiterMode, 2);
      expect(migrated.preampDb, -1.5);
      expect(migrated.autoPreampEnabled, isFalse);
      expect(migrated.autoVirtualBassEnabled, isFalse);
      expect(migrated.silenceHygieneEnabled, isFalse);
      expect(migrated.autoBassEnabled, isFalse);
      expect(migrated.autoGainEnabled, isFalse);
    });
  });
}
