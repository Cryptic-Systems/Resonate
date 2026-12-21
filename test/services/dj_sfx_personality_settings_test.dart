import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:resonate/dj_engine/core/dj_policy.dart';
import 'package:resonate/services/dj_mode_settings_store.dart';
import 'package:resonate/services/dj_sfx_selection_policy.dart';

void main() {
  group('Automatic DJ SFX personality persistence', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('defaults to Balanced for existing and fresh installs', () async {
      expect(
        await DjModeSettingsStore.sfxPersonality(),
        DjSfxPersonality.balanced,
      );
    });

    test('persists each personality independently', () async {
      await DjModeSettingsStore.setSfxPersonality(DjSfxPersonality.party);
      expect(
        await DjModeSettingsStore.sfxPersonality(),
        DjSfxPersonality.party,
      );
      expect(
        await DjModeSettingsStore.mixingAggressiveness(),
        DjAggressiveness.balanced,
      );
    });

    test('unknown persisted values safely fall back to Balanced', () async {
      SharedPreferences.setMockInitialValues({
        'dj_mode_sfx_personality': 'unexpected-future-value',
      });
      expect(
        await DjModeSettingsStore.sfxPersonality(),
        DjSfxPersonality.balanced,
      );
    });
  });
}
