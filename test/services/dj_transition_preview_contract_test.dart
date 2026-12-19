import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/services/dj_transition_preview_contract.dart';

void main() {
  test('discloses that every selected strategy is not executed by the preview', () {
    for (final kind in DjTransitionKind.values) {
      final disclosure = DjTransitionPreviewContract.disclosureFor(kind);
      expect(disclosure, contains(kind.name));
      expect(disclosure, contains('equal-power volume ramp'));
      expect(disclosure, contains('does not execute'));
      expect(disclosure, contains('bass ducking'));
      expect(disclosure, contains('transition SFX'));
      expect(disclosure, contains('tempo/pitch adjustments'));
    }
  });

  test('started status does not claim the selected strategy was rendered', () {
    for (final kind in DjTransitionKind.values) {
      final status = DjTransitionPreviewContract.startedStatusFor(kind);
      expect(status, contains('equal-power blend'));
      expect(status, contains(kind.name));
      expect(status, contains('not applied'));
    }
  });
}
