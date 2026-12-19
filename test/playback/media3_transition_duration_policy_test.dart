import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/playback/media3_transition_duration_policy.dart';

void main() {
  group('Media3TransitionDurationPolicy', () {
    test('preserves phrase-length blends beyond fifteen seconds', () {
      expect(Media3TransitionDurationPolicy.planned(30000), 30000);
      expect(Media3TransitionDurationPolicy.planned(64000), 64000);
    });

    test('enforces the minimum executable fade and native integer ceiling', () {
      expect(Media3TransitionDurationPolicy.planned(500), 2000);
      expect(Media3TransitionDurationPolicy.planned(0x80000000), 0x7fffffff);
    });
  });
}
