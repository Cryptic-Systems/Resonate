import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_capability_registry.dart';

void main() {
  group('CompanionCapabilityRegistry', () {
    test('capability IDs are unique and resolvable', () {
      final ids = CompanionCapabilityRegistry.all.map((item) => item.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final id in ids) {
        expect(CompanionCapabilityRegistry.byId(id), isNotNull);
      }
    });

    test('model has no executable capabilities before policy integration', () {
      expect(CompanionCapabilityRegistry.modelCallable, isEmpty);
    });

    test('mix generation, evolution, editing, rebuilding and export are excluded', () {
      final excludedIds = CompanionCapabilityRegistry.excluded
          .map((item) => item.id)
          .toSet();
      expect(excludedIds, contains('mix.create'));
      expect(excludedIds, contains('mix.evolve_edit_rebuild'));
      expect(excludedIds, contains('data.export'));
    });

    test('legacy deterministic actions are listed separately', () {
      final ids = CompanionCapabilityRegistry.executableLegacyActions
          .map((item) => item.id)
          .toSet();
      expect(ids, contains('companion.explain_session'));
      expect(ids, contains('playback.play_similar_tracks'));
      expect(ids, contains('intelligence.adjust_exploration'));
      expect(ids, contains('intelligence.avoid_current_artist'));
      expect(ids, contains('playback.play_top_recommendation'));
    });
  });
}
