import 'dart:math' as math;

import 'dj_console_jog_seek_policy.dart';

/// Nominal 33⅓-RPM platter period scaled by the deck's effective playback
/// speed. Invalid values fall back to 1x; extreme values are bounded so a
/// transient provider value cannot create an unusable animation duration.
Duration djConsolePlatterPeriodForSpeed(double speed) {
  final safeSpeed = speed.isFinite && speed > 0
      ? speed.clamp(0.25, 4.0).toDouble()
      : 1.0;
  return Duration(
    microseconds: (1800000 / safeSpeed).round().clamp(1, 1 << 31).toInt(),
  );
}

/// One validated sample from a continuous platter gesture.
class DjConsoleScratchSample {
  const DjConsoleScratchSample({
    required this.anchor,
    required this.velocity,
    required this.deltaRadians,
    required this.elapsed,
  });

  /// Media timestamp represented by the platter cursor.
  final Duration anchor;

  /// Signed platter rate relative to normal playback (±4x maximum).
  final double velocity;

  final double deltaRadians;
  final Duration elapsed;
}

/// Stateful, deterministic gesture mapper. It contains no Flutter or platform
/// dependencies so pointer timing, angle wrap, track bounds and cancellation
/// can be tested independently from the audio renderer.
class DjConsoleScratchGesture {
  DjConsoleScratchGesture({
    double maximumVelocity = DjConsoleJogSeekPolicy.maximumScratchVelocity,
  }) : _maximumVelocity = maximumVelocity {
    if (!maximumVelocity.isFinite ||
        maximumVelocity <= 0 ||
        maximumVelocity > DjConsoleJogSeekPolicy.maximumScratchVelocity) {
      throw ArgumentError.value(maximumVelocity, 'maximumVelocity');
    }
  }

  final double _maximumVelocity;
  double? _lastAngle;
  Duration? _lastTimestamp;
  Duration _startPosition = Duration.zero;
  Duration _duration = Duration.zero;
  double _accumulatedRadians = 0;

  bool get isActive => _lastAngle != null && _lastTimestamp != null;

  Duration get cursor => DjConsoleJogSeekPolicy.jogSeekPreviewPosition(
        start: _startPosition,
        accumulatedRadians: _accumulatedRadians,
        duration: _duration,
      );

  void begin({
    required double angleRadians,
    required Duration timestamp,
    required Duration position,
    required Duration duration,
  }) {
    if (!angleRadians.isFinite || timestamp.isNegative ||
        position.isNegative || duration.isNegative) {
      throw ArgumentError('Scratch gesture requires finite angle and nonnegative time values.');
    }
    _lastAngle = _normalize(angleRadians);
    _lastTimestamp = timestamp;
    _startPosition = position;
    _duration = duration;
    _accumulatedRadians = 0;
  }

  /// Returns null for invalid timing or an implausible touch spike. Rejected
  /// samples still advance the observation baseline, preventing stale deltas
  /// from accumulating into a later jump.
  DjConsoleScratchSample? update({
    required double angleRadians,
    required Duration timestamp,
  }) {
    final previousAngle = _lastAngle;
    final previousTimestamp = _lastTimestamp;
    if (previousAngle == null || previousTimestamp == null ||
        !angleRadians.isFinite || timestamp <= previousTimestamp) {
      return null;
    }
    final angle = _normalize(angleRadians);
    final delta = DjConsoleJogSeekPolicy.normalizedAngleDelta(
      angle - previousAngle,
    );
    final elapsed = timestamp - previousTimestamp;
    _lastAngle = angle;
    _lastTimestamp = timestamp;

    // A fast finger movement must not leave the native renderer stuck at the
    // previous zero-velocity hold. Limit the represented platter rate instead
    // of dropping the whole sample; the visual platter and audio cursor then
    // advance by the same bounded angular distance.
    final elapsedSeconds =
        elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final maximumDeltaRadians =
        math.pi * 2 * _maximumVelocity * elapsedSeconds / 1.8;
    final appliedDelta = delta.clamp(
      -maximumDeltaRadians,
      maximumDeltaRadians,
    ).toDouble();
    final velocity = DjConsoleJogSeekPolicy.scratchVelocity(
      deltaRadians: appliedDelta,
      elapsed: elapsed,
    );
    if (velocity == null) return null;

    _accumulatedRadians += appliedDelta;
    return DjConsoleScratchSample(
      anchor: cursor,
      velocity: velocity,
      deltaRadians: appliedDelta,
      elapsed: elapsed,
    );
  }

  void end() {
    _lastAngle = null;
    _lastTimestamp = null;
  }

  void cancel() => end();

  static double _normalize(double angle) {
    var value = angle;
    while (value > math.pi) {
      value -= math.pi * 2;
    }
    while (value < -math.pi) {
      value += math.pi * 2;
    }
    return value;
  }
}
