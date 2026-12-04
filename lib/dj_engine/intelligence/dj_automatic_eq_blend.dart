/// Bounded three-band EQ curves for an automatic two-deck transition.
/// Values are temporary dB offsets; the native registry composes them with
/// persistent Player EQ and the independent manual DJ channel EQ.
class DjAutomaticEqBlend {
  const DjAutomaticEqBlend({
    required this.outgoingGainsDb,
    required this.incomingGainsDb,
  });

  static const centersHz = <double>[80.0, 1000.0, 10000.0];

  final List<double> outgoingGainsDb;
  final List<double> incomingGainsDb;

  static DjAutomaticEqBlend? plan({
    required double progress,
    double incomingBassDuckDb = -1.2,
  }) {
    if (!progress.isFinite || progress < 0.0 || progress > 1.0 ||
        !incomingBassDuckDb.isFinite) return null;

    final p = progress * progress * (3.0 - 2.0 * progress);
    final duck = incomingBassDuckDb.clamp(-6.0, 0.0).toDouble();
    final midLift = 0.5 * (p * (1.0 - p) * 4.0);
    final incoming = <double>[
      duck * (1.0 - p),
      -0.6 * (1.0 - p) + midLift,
      0.3 * (1.0 - p) + 0.2 * midLift,
    ];
    final outgoing = <double>[
      -2.0 * p,
      -0.8 * p,
      -0.3 * p,
    ];
    return DjAutomaticEqBlend(
      outgoingGainsDb: List<double>.unmodifiable(outgoing),
      incomingGainsDb: List<double>.unmodifiable(incoming),
    );
  }
}
