import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/screens/dj_console_scratch_gesture.dart';
import 'package:resonate/screens/dj_console_jog_seek_policy.dart';

void main() {
  group('DJ console platter motor speed', () {
    test('uses 1.8 seconds per revolution at 1x', () {
      expect(djConsolePlatterPeriodForSpeed(1.0),
          const Duration(milliseconds: 1800));
    });

    test('tracks faster and slower deck playback', () {
      expect(djConsolePlatterPeriodForSpeed(2.0),
          const Duration(milliseconds: 900));
      expect(djConsolePlatterPeriodForSpeed(0.5),
          const Duration(milliseconds: 3600));
    });

    test('falls back for invalid speed and bounds extreme speed', () {
      expect(djConsolePlatterPeriodForSpeed(double.nan),
          const Duration(milliseconds: 1800));
      expect(djConsolePlatterPeriodForSpeed(0),
          const Duration(milliseconds: 1800));
      expect(djConsolePlatterPeriodForSpeed(double.infinity),
          const Duration(milliseconds: 1800));
      expect(djConsolePlatterPeriodForSpeed(100),
          const Duration(milliseconds: 450));
    });
  });

  group('global platter coordinate frame', () {
    test('keeps forward and reverse angle deltas independent of artwork rotation', () {
      const centerX = 300.0;
      const centerY = 240.0;
      const radius = 90.0;
      double angleAt(double radians) => math.atan2(
            centerY + math.sin(radians) * radius - centerY,
            centerX + math.cos(radians) * radius - centerX,
          );

      final forwardStart = angleAt(0);
      final forwardHalfTurn = angleAt(math.pi);
      final forwardFullTurn = angleAt(math.pi * 2);
      expect(
        DjConsoleJogSeekPolicy.normalizedAngleDelta(
          forwardHalfTurn - forwardStart,
        ).abs(),
        closeTo(math.pi, 0.000001),
      );
      expect(
        DjConsoleJogSeekPolicy.normalizedAngleDelta(
          forwardFullTurn - angleAt(math.pi * 1.75),
        ),
        greaterThan(0),
      );

      final reverseDelta = DjConsoleJogSeekPolicy.normalizedAngleDelta(
        angleAt(-math.pi / 2) - angleAt(0),
      );
      expect(reverseDelta, lessThan(0));
    });
  });

  group('DjConsoleScratchGesture', () {
    test('maps forward motion to signed velocity and media cursor', () {
      final gesture = DjConsoleScratchGesture();
      gesture.begin(
        angleRadians: 0,
        timestamp: Duration.zero,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 2),
      );

      final sample = gesture.update(
        angleRadians: math.pi / 2,
        timestamp: const Duration(milliseconds: 450),
      );

      expect(sample, isNotNull);
      expect(sample!.velocity, closeTo(1.0, 0.000001));
      expect(sample.anchor, const Duration(milliseconds: 10450));
      expect(gesture.cursor, sample.anchor);
    });

    test('touching without moving produces a zero-velocity hold sample', () {
      final gesture = DjConsoleScratchGesture();
      gesture.begin(
        angleRadians: math.pi / 3,
        timestamp: Duration.zero,
        position: const Duration(seconds: 42),
        duration: const Duration(minutes: 2),
      );

      final sample = gesture.update(
        angleRadians: math.pi / 3,
        timestamp: const Duration(milliseconds: 250),
      );

      expect(sample, isNotNull);
      expect(sample!.velocity, 0.0);
      expect(sample.anchor, const Duration(seconds: 42));
      expect(gesture.cursor, const Duration(seconds: 42));
    });

    test('reverse movement produces negative velocity and rewinds cursor', () {
      final gesture = DjConsoleScratchGesture();
      gesture.begin(
        angleRadians: 0,
        timestamp: Duration.zero,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 2),
      );

      final sample = gesture.update(
        angleRadians: -math.pi / 2,
        timestamp: const Duration(milliseconds: 450),
      );

      expect(sample, isNotNull);
      expect(sample!.velocity, closeTo(-1.0, 0.000001));
      expect(sample.anchor, const Duration(milliseconds: 9550));
    });

    test('normalizes touch angle across the pi boundary', () {
      final gesture = DjConsoleScratchGesture();
      gesture.begin(
        angleRadians: math.pi - 0.1,
        timestamp: Duration.zero,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 2),
      );

      final sample = gesture.update(
        angleRadians: -math.pi + 0.1,
        timestamp: const Duration(milliseconds: 100),
      );

      expect(sample, isNotNull);
      expect(sample!.deltaRadians, closeTo(0.2, 0.000001));
      expect(sample.anchor.inMicroseconds, 10057296);
    });

    test('rejects out-of-order timestamps but bounds fast platter movement', () {
      final gesture = DjConsoleScratchGesture();
      gesture.begin(
        angleRadians: 0,
        timestamp: const Duration(milliseconds: 100),
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 2),
      );

      expect(
        gesture.update(
          angleRadians: 0.2,
          timestamp: const Duration(milliseconds: 100),
        ),
        isNull,
      );
      final fast = gesture.update(
        angleRadians: 1.0,
        timestamp: const Duration(milliseconds: 110),
      );
      expect(fast, isNotNull);
      expect(fast!.velocity, closeTo(4.0, 0.000001));
      expect(fast.deltaRadians, lessThan(1.0));
      expect(gesture.cursor, const Duration(milliseconds: 10040));
    });

    test('clamps cursor to track boundaries and cancellation clears state', () {
      final gesture = DjConsoleScratchGesture();
      gesture.begin(
        angleRadians: 0,
        timestamp: Duration.zero,
        position: const Duration(milliseconds: 100),
        duration: const Duration(seconds: 30),
      );
      gesture.update(
        angleRadians: -math.pi / 2,
        timestamp: const Duration(milliseconds: 450),
      );
      expect(gesture.cursor, Duration.zero);

      gesture.cancel();
      expect(gesture.isActive, isFalse);
      expect(
        gesture.update(
          angleRadians: 0.1,
          timestamp: const Duration(seconds: 1),
        ),
        isNull,
      );
    });

    test('end clears pointer timing but preserves last cursor for release', () {
      final gesture = DjConsoleScratchGesture();
      gesture.begin(
        angleRadians: 0,
        timestamp: Duration.zero,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 2),
      );
      gesture.update(
        angleRadians: math.pi / 4,
        timestamp: const Duration(milliseconds: 225),
      );
      final cursor = gesture.cursor;

      gesture.end();

      expect(gesture.isActive, isFalse);
      expect(gesture.cursor, cursor);
    });
  });
}
