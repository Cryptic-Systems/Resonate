import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/dj_engine/intelligence/dj_automatic_gain_match.dart';

DjTrackProfile profile({
  required String id,
  double rms = -18,
  double peak = -3,
  double confidence = 0.9,
}) => DjTrackProfile(
  songId: id,
  analysisConfidence: confidence,
  dspAnalysis: DspAnalysisMetrics(
    samplePeakDb: peak,
    truePeakDb: peak,
    rmsDb: rms,
    crestDb: (peak - rms).clamp(0.0, 30.0),
    bassEnergyDb: -20,
  ),
);

void main() {
  group('DjAutomaticGainMatch', () {
    test('trims a louder incoming track', () {
      final match = DjAutomaticGainMatch.plan(
        outgoing: profile(id: 'a', rms: -18),
        incoming: profile(id: 'b', rms: -12, peak: -2),
      );
      expect(match?.incomingGainDb, -6);
    });

    test('boosts a quieter incoming track only within true-peak headroom', () {
      final match = DjAutomaticGainMatch.plan(
        outgoing: profile(id: 'a', rms: -18),
        incoming: profile(id: 'b', rms: -24, peak: -2),
      );
      expect(match?.incomingGainDb, 1);
      expect(match!.incomingLinearGain, closeTo(1.122018, 0.00001));
    });

    test('does not boost a source without peak headroom', () {
      final match = DjAutomaticGainMatch.plan(
        outgoing: profile(id: 'a', rms: -18),
        incoming: profile(id: 'b', rms: -24, peak: -0.2),
      );
      expect(match?.incomingGainDb, 0);
    });

    test('bounds extreme differences', () {
      final loud = DjAutomaticGainMatch.plan(
        outgoing: profile(id: 'a', rms: -30),
        incoming: profile(id: 'b', rms: -10, peak: -4),
      );
      expect(loud?.incomingGainDb, -6);
      final quiet = DjAutomaticGainMatch.plan(
        outgoing: profile(id: 'a', rms: -10),
        incoming: profile(id: 'b', rms: -40, peak: -20),
      );
      expect(quiet?.incomingGainDb, 3);
    });

    test('skips mismatched, unmeasured, or low-confidence profiles', () {
      expect(DjAutomaticGainMatch.plan(
        outgoing: profile(id: 'same'),
        incoming: profile(id: 'same'),
      ), isNull);
      expect(DjAutomaticGainMatch.plan(
        outgoing: profile(id: 'a'),
        incoming: profile(id: 'b', confidence: 0.2),
      ), isNull);
      expect(DjAutomaticGainMatch.plan(
        outgoing: DjTrackProfile(songId: 'a'),
        incoming: profile(id: 'b'),
      ), isNull);
    });
  });
}
