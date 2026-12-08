/// Resolves the execution duration for a validated automatic DJ handoff.
class Media3TransitionDurationPolicy {
  const Media3TransitionDurationPolicy._();

  /// Planned musical fades are bounded by the Dart/native integer contract.
  /// Track availability and the outgoing tail guard are applied by the caller.
  static int planned(int durationMs) =>
      durationMs.clamp(2000, 0x7fffffff).toInt();
}
