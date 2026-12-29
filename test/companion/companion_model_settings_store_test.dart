import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:resonate/services/companion_context_assembler.dart';
import 'package:resonate/services/companion_model_settings_store.dart';

void main() {
  group('CompanionModelSettingsStore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('defaults to disabled with no consent or context disclosure', () async {
      final settings = await CompanionModelSettingsStore.load();

      expect(settings.modelEnabled, isFalse);
      expect(settings.modelConsentGranted, isFalse);
      expect(settings.dataDisclosureApproved, isFalse);
      expect(settings.autonomy, CompanionModelAutonomy.suggest);
      expect(settings.contextDisclosure.currentTrackMetadata, isFalse);
      expect(settings.contextDisclosure.playbackState, isFalse);
      expect(settings.contextDisclosure.activeMode, isFalse);
      expect(settings.contextDisclosure.audioConfiguration, isFalse);
      expect(settings.contextDisclosure.sleepTimerState, isFalse);
      expect(settings.contextDisclosure.libraryCounts, isFalse);
      expect(settings.contextDisclosure.localIntelligenceState, isFalse);
      expect(settings.contextDisclosure.listeningSessionSummary, isFalse);
    });

    test('model cannot be enabled without explicit model consent', () async {
      await expectLater(
        CompanionModelSettingsStore.setModelEnabled(true),
        throwsA(isA<StateError>()),
      );
      expect((await CompanionModelSettingsStore.load()).modelEnabled, isFalse);
    });

    test('context cannot be disclosed without separate data approval', () async {
      await CompanionModelSettingsStore.setModelConsentGranted(true);
      await expectLater(
        CompanionModelSettingsStore.setContextDisclosure(
          const CompanionContextDisclosure(currentTrackMetadata: true),
        ),
        throwsA(isA<StateError>()),
      );
      expect(
        (await CompanionModelSettingsStore.load())
            .contextDisclosure.currentTrackMetadata,
        isFalse,
      );
    });

    test('revoking model consent disables model and clears context approval', () async {
      await CompanionModelSettingsStore.setModelConsentGranted(true);
      await CompanionModelSettingsStore.setModelEnabled(true);
      await CompanionModelSettingsStore.setDataDisclosureApproved(true);
      await CompanionModelSettingsStore.setContextDisclosure(
        const CompanionContextDisclosure(
          currentTrackMetadata: true,
          playbackState: true,
        ),
      );

      await CompanionModelSettingsStore.setModelConsentGranted(false);
      final settings = await CompanionModelSettingsStore.load();

      expect(settings.modelEnabled, isFalse);
      expect(settings.modelConsentGranted, isFalse);
      expect(settings.dataDisclosureApproved, isFalse);
      expect(settings.contextDisclosure.currentTrackMetadata, isFalse);
      expect(settings.contextDisclosure.playbackState, isFalse);
    });

    test('revoking context approval clears every context category', () async {
      await CompanionModelSettingsStore.setModelConsentGranted(true);
      await CompanionModelSettingsStore.setDataDisclosureApproved(true);
      await CompanionModelSettingsStore.setContextDisclosure(
        const CompanionContextDisclosure(
          currentTrackMetadata: true,
          playbackState: true,
          activeMode: true,
          audioConfiguration: true,
          sleepTimerState: true,
          libraryCounts: true,
          localIntelligenceState: true,
          listeningSessionSummary: true,
        ),
      );

      await CompanionModelSettingsStore.setDataDisclosureApproved(false);
      final settings = await CompanionModelSettingsStore.load();

      expect(settings.dataDisclosureApproved, isFalse);
      expect(settings.contextDisclosure.currentTrackMetadata, isFalse);
      expect(settings.contextDisclosure.playbackState, isFalse);
      expect(settings.contextDisclosure.activeMode, isFalse);
      expect(settings.contextDisclosure.audioConfiguration, isFalse);
      expect(settings.contextDisclosure.sleepTimerState, isFalse);
      expect(settings.contextDisclosure.libraryCounts, isFalse);
      expect(settings.contextDisclosure.localIntelligenceState, isFalse);
      expect(settings.contextDisclosure.listeningSessionSummary, isFalse);
    });
  });
}
