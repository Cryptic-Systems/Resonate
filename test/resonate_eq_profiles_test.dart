import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/dsp_settings.dart';
import 'package:resonate/providers/equalizer_provider.dart';

void main() {
  group('Resonate first-party EQ profiles', () {
    test('sound profiles preserve the listener manual limiter switch', () {
      final profile = DspSettings(
        limiterEnabled: true,
        limiterMode: 3,
        limiterThresholdDb: -4,
      );
      final manuallyDisabled = DspSettings(limiterEnabled: false);
      final disabledResult = EqualizerProvider.preserveManualLimiterPreference(
        profileSettings: profile,
        currentSettings: manuallyDisabled,
      );
      expect(disabledResult.limiterEnabled, isFalse);
      expect(disabledResult.limiterMode, 3);
      expect(disabledResult.limiterThresholdDb, -4);

      final manuallyEnabled = DspSettings(limiterEnabled: true);
      final enabledResult = EqualizerProvider.preserveManualLimiterPreference(
        profileSettings: profile.copyWith(limiterEnabled: false),
        currentSettings: manuallyEnabled,
      );
      expect(enabledResult.limiterEnabled, isTrue);
    });

    test('are available alongside every classic built-in preset', () {
      final classicNames =
          EqualizerProvider.builtInPresets.map((preset) => preset.name).toSet();
      final resonateNames = EqualizerProvider.resonatePresets
          .map((preset) => preset.name)
          .toSet();

      expect(resonateNames, {
        'Resonate Signature',
        'Resonate Warmth',
        'Resonate Clarity',
        'Resonate Afterhours',
        'Resonate Pulse',
        'Resonate Deep Bass',
        'Resonate Drive',
        'Resonate Focus',
        'Resonate Speaker',
        'Resonate Vocal Presence',
      });
      expect(resonateNames.intersection(classicNames), isEmpty);
      expect(EqualizerProvider.resonatePresets, hasLength(10));
      expect(
        EqualizerProvider.resonatePresets.every(
          (preset) => preset.category == 'Resonate',
        ),
        isTrue,
      );
    });

    test('use finite, restrained 10-band curves within the supported range', () {
      for (final preset in EqualizerProvider.resonatePresets) {
        expect(preset.gains, hasLength(10), reason: preset.name);
        expect(preset.gains.every((gain) => gain.isFinite), isTrue,
            reason: preset.name);
        expect(preset.gains.every((gain) => gain >= -12 && gain <= 12), isTrue,
            reason: preset.name);
        expect(preset.gains.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(2.5),
            reason: preset.name);
        expect(preset.gains.reduce((a, b) => a < b ? a : b), greaterThanOrEqualTo(-1),
            reason: preset.name);
      }
    });

    test('expand onto the studio grid without losing the profile endpoints', () {
      for (final preset in EqualizerProvider.resonatePresets) {
        final expanded = EqualizerProvider.expandGainsToStudio(preset.gains);
        expect(expanded, hasLength(EqualizerProvider.studioFrequencies.length));
        expect(expanded.first, closeTo(preset.gains.first, 0.0001));
        expect(expanded.last, closeTo(preset.gains.last, 0.0001));
        expect(expanded.every((gain) => gain.isFinite), isTrue);
      }
    });

    test('advanced profiles use the studio-grid Q unless a filter is intentional', () {
      final profiles = EqualizerProvider.advancedSoundProfileCatalog;
      expect(profiles, hasLength(4));
      for (final profile in profiles) {
        final filters = profile.settings.parametricEqBands;
        expect(filters, hasLength(EqualizerProvider.studioFrequencies.length),
            reason: profile.name);
        expect(
          filters.every((band) => band.q != 1.0),
          isTrue,
          reason: '${profile.name} must not inherit the overly broad Q=1.0 default',
        );
        expect(
          filters.every((band) => band.q >= 0.1 && band.q <= 18),
          isTrue,
          reason: profile.name,
        );
      }
    });

    test('saved studio curves take precedence over catalogue preset names', () {
      expect(
        EqualizerProvider.shouldUsePresetFallback(hasSavedStudioCurve: true),
        isFalse,
      );
      expect(
        EqualizerProvider.shouldUsePresetFallback(hasSavedStudioCurve: false),
        isTrue,
      );
    });

    test('each profile has a distinct curve', () {
      final curves = EqualizerProvider.resonatePresets
          .map((preset) => preset.gains.join(','))
          .toSet();
      expect(curves, hasLength(EqualizerProvider.resonatePresets.length));
    });
  });
}
