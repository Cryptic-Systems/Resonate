import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/services/dj_transition_preview_contract.dart';

void main() {
  test('breakdown drop is identified as the only strategy-specific preview', () {
    expect(DjTransitionPreviewContract.executesSelectedStrategy(DjTransitionKind.breakdownDrop), isTrue);
    expect(DjTransitionPreviewContract.modeLabelFor(DjTransitionKind.breakdownDrop), 'Breakdown-drop preview');
    expect(DjTransitionPreviewContract.disclosureFor(DjTransitionKind.breakdownDrop), contains('applies the breakdown-drop gain envelope'));
  });

  test('selected preview SFX is disclosed and reported as synchronized', () {
    final disclosure = DjTransitionPreviewContract.disclosureFor(
      DjTransitionKind.breakdownDrop,
      sfxEnabled: true,
    );
    expect(disclosure, contains('verified catalogue SFX'));
    expect(disclosure, isNot(contains('Transition SFX is not applied')));
    expect(
      DjTransitionPreviewContract.startedStatusFor(
        DjTransitionKind.breakdownDrop,
        sfxEnabled: true,
      ),
      contains('tail is allowed to finish'),
    );
  });

  test('unsupported strategies disclose the selected-curve reference fallback', () {
    for (final kind in DjTransitionKind.values.where((value) => value != DjTransitionKind.breakdownDrop)) {
      expect(DjTransitionPreviewContract.executesSelectedStrategy(kind), isFalse);
      expect(DjTransitionPreviewContract.modeLabelFor(kind), 'Selected-curve reference blend');
      expect(DjTransitionPreviewContract.disclosureFor(kind), contains('not yet rendered'));
      expect(DjTransitionPreviewContract.startedStatusFor(kind), contains('not yet implemented'));
    }
  });
}
