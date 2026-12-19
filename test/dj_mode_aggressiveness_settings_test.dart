import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:resonate/dj_engine/core/dj_policy.dart';
import 'package:resonate/services/dj_mode_settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('independent Automatic DJ aggressiveness settings', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('migrates the legacy value into both controls only once', () async {
      SharedPreferences.setMockInitialValues({
        'dj_mode_aggressiveness': 'musical',
      });

      await DjModeSettingsStore.migrateAggressivenessPreferences();

      expect(await DjModeSettingsStore.mixingAggressiveness(),
          DjAggressiveness.musical);
      expect(await DjModeSettingsStore.effectsAggressiveness(),
          DjAggressiveness.musical);

      await DjModeSettingsStore.setMixingAggressiveness(DjAggressiveness.safe);
      await DjModeSettingsStore.migrateAggressivenessPreferences();

      expect(await DjModeSettingsStore.mixingAggressiveness(),
          DjAggressiveness.safe);
      expect(await DjModeSettingsStore.effectsAggressiveness(),
          DjAggressiveness.musical);
    });

    test('keeps the two controls independent after migration', () async {
      SharedPreferences.setMockInitialValues({
        'dj_mode_aggressiveness': 'balanced',
      });
      await DjModeSettingsStore.migrateAggressivenessPreferences();

      await DjModeSettingsStore.setMixingAggressiveness(DjAggressiveness.safe);
      await DjModeSettingsStore.setEffectsAggressiveness(DjAggressiveness.musical);

      expect(await DjModeSettingsStore.mixingAggressiveness(),
          DjAggressiveness.safe);
      expect(await DjModeSettingsStore.effectsAggressiveness(),
          DjAggressiveness.musical);
    });

    test('defaults both controls to Balanced for a fresh install', () async {
      await DjModeSettingsStore.migrateAggressivenessPreferences();

      expect(await DjModeSettingsStore.mixingAggressiveness(),
          DjAggressiveness.balanced);
      expect(await DjModeSettingsStore.effectsAggressiveness(),
          DjAggressiveness.balanced);
    });

    test('does not overwrite a previously saved independent preference', () async {
      SharedPreferences.setMockInitialValues({
        'dj_mode_aggressiveness': 'musical',
        'dj_mode_mixing_aggressiveness': 'safe',
      });

      await DjModeSettingsStore.migrateAggressivenessPreferences();

      expect(await DjModeSettingsStore.mixingAggressiveness(),
          DjAggressiveness.safe);
      expect(await DjModeSettingsStore.effectsAggressiveness(),
          DjAggressiveness.musical);
    });
  });
}
