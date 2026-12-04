class DjBeatDriftDecision {
  final double speed;
  final int holdMs;
  final int driftMs;

  const DjBeatDriftDecision({
    required this.speed,
    required this.holdMs,
    required this.driftMs,
  });
}

/// Conservative runtime phase correction. It never chooses a beat or seeks;
/// it only decides whether a tiny temporary speed adjustment is safe.
class DjBeatDriftCorrector {
  const DjBeatDriftCorrector();

  DjBeatDriftDecision? decide({
    required int driftMs,
    required double bpm,
    required double baseSpeed,
    double maxCorrectionPercent = 0.6,
  }) {
    if (!bpm.isFinite || bpm < 40 || bpm > 240) return null;
    if (!baseSpeed.isFinite || baseSpeed <= 0 || !maxCorrectionPercent.isFinite) return null;

    final absDrift = driftMs.abs();
    final periodMs = 60000.0 / bpm;
    final toleranceMs = periodMs.clamp(55.0, 90.0);
    if (absDrift <= 18 || absDrift > toleranceMs) return null;

    // If the incoming track is ahead (positive drift), slow it briefly.
    // If it is behind (negative drift), speed it up briefly.
    final correction = maxCorrectionPercent.clamp(0.1, 1.0) / 100.0;
    final multiplier = driftMs > 0 ? 1.0 - correction : 1.0 + correction;
    final speed = (baseSpeed * multiplier).clamp(0.5, 2.0).toDouble();

    return DjBeatDriftDecision(
      speed: speed,
      holdMs: 650,
      driftMs: driftMs,
    );
  }

  /// Signed distance between the next beat on each deck.
  ///
  /// Positive means the incoming deck's next beat arrives sooner (it is ahead),
  /// so a gentle slowdown is appropriate. Negative means it is behind.
  /// Returns null unless both beat grids provide a trustworthy next beat.
  int? phaseDriftMs({
    required List<int> outgoingBeatMs,
    required List<int> incomingBeatMs,
    required int outgoingPositionMs,
    required int incomingPositionMs,
    double outgoingSpeed = 1.0,
    double incomingSpeed = 1.0,
  }) {
    if (outgoingPositionMs < 0 || incomingPositionMs < 0 ||
        !outgoingSpeed.isFinite || !incomingSpeed.isFinite ||
        outgoingSpeed < 0.5 || outgoingSpeed > 2.0 ||
        incomingSpeed < 0.5 || incomingSpeed > 2.0 ||
        outgoingBeatMs.length < 2 || incomingBeatMs.length < 2) {
      return null;
    }
    int? nextBeat(List<int> beats, int position) {
      var previous = -1;
      for (final beat in beats) {
        if (beat < 0 || beat <= previous) return null;
        previous = beat;
      }
      for (final beat in beats) {
        if (beat >= position) return beat;
      }
      return null;
    }

    final outgoingNext = nextBeat(outgoingBeatMs, outgoingPositionMs);
    final incomingNext = nextBeat(incomingBeatMs, incomingPositionMs);
    if (outgoingNext == null || incomingNext == null) return null;
    final outgoingWait = outgoingNext - outgoingPositionMs;
    final incomingWait = incomingNext - incomingPositionMs;
    // Compare wall-clock time-to-beat, not raw media-time offsets. The two
    // decks may already be running at different tempo-match speeds.
    return ((outgoingWait / outgoingSpeed) -
            (incomingWait / incomingSpeed)).round();
  }
}
