import 'dart:math' as math;

/// Maps platter rotation to bounded, one-shot seek previews.
/// The platter preview keeps microsecond precision until the single seek commit.
class DjConsoleJogSeekPolicy {
  const DjConsoleJogSeekPolicy._();

  static const double millisecondsPerRevolution = 8000;
  static const double scratchMillisecondsPerRevolution = 1800;
  static const double maximumScratchVelocity = 4.0;

  /// Maps accumulated platter rotation to a track-time seek target.
  /// One revolution represents 1.8 seconds at 33⅓ RPM.
  static Duration jogSeekPreviewPosition({
    required Duration start,
    required double accumulatedRadians,
    required Duration duration,
  }) {
    final maximumUs = math.max(0, duration.inMicroseconds).toInt();
    final safeStartUs = start.inMicroseconds.clamp(0, maximumUs).toInt();
    if (!accumulatedRadians.isFinite) {
      return Duration(microseconds: safeStartUs);
    }
    const microsecondsPerRevolution = 1800000.0;
    final deltaUs =
        (accumulatedRadians / (math.pi * 2) * microsecondsPerRevolution)
            .round();
    final targetUs = (safeStartUs + deltaUs).clamp(0, maximumUs).toInt();
    return Duration(microseconds: targetUs);
  }

  /// Converts a touch angular delta over its measured interval into signed
  /// platter velocity. One revolution per 1.8 seconds is 1x playback.
  /// Invalid timing and implausible spikes fail closed instead of publishing
  /// a stale or unbounded command to the native audio thread.
  static double? scratchVelocity({
    required double deltaRadians,
    required Duration elapsed,
  }) {
    if (!deltaRadians.isFinite || elapsed.inMicroseconds <= 0) return null;
    final revolutions = deltaRadians / (math.pi * 2);
    final elapsedSeconds = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final velocity = revolutions *
        (scratchMillisecondsPerRevolution / 1000.0) /
        elapsedSeconds;
    if (!velocity.isFinite) return null;
    return velocity.clamp(-maximumScratchVelocity, maximumScratchVelocity).toDouble();
  }

  static double normalizedAngleDelta(double radians) {
    if (!radians.isFinite) return 0;
    var value = radians;
    while (value > math.pi) {
      value -= math.pi * 2;
    }
    while (value < -math.pi) {
      value += math.pi * 2;
    }
    return value;
  }

  static Duration targetPosition({
    required Duration start,
    required double deltaRadians,
    required Duration duration,
  }) {
    final maximumMs = math.max(0, duration.inMilliseconds).toInt();
    final safeStartMs = start.inMilliseconds.clamp(0, maximumMs).toInt();
    if (!deltaRadians.isFinite) {
      return Duration(milliseconds: safeStartMs);
    }
    final deltaMs = (deltaRadians / (math.pi * 2) *
            millisecondsPerRevolution)
        .round();
    final targetMs = (safeStartMs + deltaMs).clamp(0, maximumMs).toInt();
    return Duration(milliseconds: targetMs);
  }
}
