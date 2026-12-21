import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/manual_mix_track_cue_policy.dart';

void main() {
  group('ManualMixTrackCuePolicy', () {
    test('accepts a valid source window including the exact track end', () {
      expect(
        ManualMixTrackCuePolicy.isValid(
          durationMs: 180000,
          cueInMs: 12000,
          cueOutMs: 180000,
        ),
        isTrue,
      );
    });

    test('rejects empty, reversed, negative and out-of-duration windows', () {
      for (final cues in [
        (-1, 1000),
        (1000, 1000),
        (2000, 1000),
        (0, 180001),
      ]) {
        expect(
          ManualMixTrackCuePolicy.isValid(
            durationMs: 180000,
            cueInMs: cues.$1,
            cueOutMs: cues.$2,
          ),
          isFalse,
        );
      }
    });

    test('parses and formats minute-second timecodes', () {
      expect(ManualMixTrackCuePolicy.parseTimecode('0:00'), 0);
      expect(ManualMixTrackCuePolicy.parseTimecode('3:07'), 187000);
      expect(ManualMixTrackCuePolicy.parseTimecode('180:00'), 10800000);
      expect(ManualMixTrackCuePolicy.parseTimecode('3:60'), isNull);
      expect(ManualMixTrackCuePolicy.parseTimecode('3:7'), isNull);
      expect(ManualMixTrackCuePolicy.parseTimecode('-1:00'), isNull);
      expect(ManualMixTrackCuePolicy.formatTimecode(187999), '3:07');
    });
  });
}
