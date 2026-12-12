import 'dart:math' as math;

import '../core/dj_types.dart';

/// Confidence-gated pairwise level trim for an automatic two-deck handoff.
///
/// Profiles currently provide sampled PCM RMS and an oversampled peak estimate,
/// not integrated LUFS. This planner therefore makes a conservative RMS-based
/// correction and never labels it as LUFS normalization.
class DjAutomaticGainMatch {
  const DjAutomaticGainMatch({required this.incomingGainDb});

  static const double minTrimDb = -6.0;
  static const double maxBoostDb = 3.0;
  static const double truePeakCeilingDbfs = -1.0;
  static const double minimumProfileConfidence = 0.45;

  final double incomingGainDb;

  double get incomingLinearGain => _toLinear(incomingGainDb);

  static DjAutomaticGainMatch? plan({
    required DjTrackProfile? outgoing,
    required DjTrackProfile? incoming,
  }) {
    if (outgoing == null || incoming == null ||
        outgoing.songId.isEmpty || incoming.songId.isEmpty ||
        outgoing.songId == incoming.songId ||
        outgoing.analysisConfidence < minimumProfileConfidence ||
        incoming.analysisConfidence < minimumProfileConfidence) {
      return null;
    }
    final a = outgoing.dspAnalysis;
    final b = incoming.dspAnalysis;
    if (!a.isMeasured || !b.isMeasured || !a.isValid || !b.isValid ||
        a.rmsDb < -60.0 || a.rmsDb > -6.0 ||
        b.rmsDb < -60.0 || b.rmsDb > -6.0 ||
        b.truePeakDb < -60.0 || b.truePeakDb > 6.0) {
      return null;
    }

    final requestedDb = a.rmsDb - b.rmsDb;
    // Never boost beyond measured incoming true-peak headroom. If the source
    // already reaches the ceiling, the safe correction can only attenuate.
    final availableBoostDb =
        (truePeakCeilingDbfs - b.truePeakDb).clamp(0.0, maxBoostDb).toDouble();
    final boundedDb = requestedDb.clamp(minTrimDb, availableBoostDb).toDouble();
    if (!boundedDb.isFinite) return null;
    return DjAutomaticGainMatch(incomingGainDb: boundedDb);
  }

  static double _toLinear(double db) => math.pow(10.0, db / 20.0).toDouble();
}
