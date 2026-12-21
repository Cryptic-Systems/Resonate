import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/manual_mix_track_adjustment_policy.dart';

void main() {
  group('ManualMixTrackAdjustmentPolicy', () {
    test('accepts supported boundary and neutral values', () {
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: -60, playbackRate: 0.5), isTrue);
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: 0, playbackRate: 1), isTrue);
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: 12, playbackRate: 2), isTrue);
    });

    test('rejects values outside renderer-supported bounds', () {
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: -60.01, playbackRate: 1), isFalse);
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: 12.01, playbackRate: 1), isFalse);
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: 0, playbackRate: 0.49), isFalse);
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: 0, playbackRate: 2.01), isFalse);
    });

    test('rejects non-finite values', () {
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: double.nan, playbackRate: 1), isFalse);
      expect(ManualMixTrackAdjustmentPolicy.isValid(gainDb: 0, playbackRate: double.infinity), isFalse);
    });
  });
}
