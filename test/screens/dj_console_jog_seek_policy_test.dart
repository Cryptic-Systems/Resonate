import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/screens/dj_console_jog_seek_policy.dart';

void main() {
  group('DjConsoleJogSeekPolicy', () {
    test('one full revolution advances eight seconds', () {
      final result = DjConsoleJogSeekPolicy.targetPosition(
        start: const Duration(seconds: 20),
        deltaRadians: math.pi * 2,
        duration: const Duration(minutes: 3),
      );
      expect(result, const Duration(seconds: 28));
    });

    test('reverse rotation moves backward', () {
      final result = DjConsoleJogSeekPolicy.targetPosition(
        start: const Duration(seconds: 20),
        deltaRadians: -math.pi,
        duration: const Duration(minutes: 3),
      );
      expect(result, const Duration(seconds: 16));
    });

    test('seek preview clamps at track boundaries', () {
      expect(
        DjConsoleJogSeekPolicy.targetPosition(
          start: const Duration(seconds: 2),
          deltaRadians: -math.pi * 2,
          duration: const Duration(minutes: 1),
        ),
        Duration.zero,
      );
      expect(
        DjConsoleJogSeekPolicy.targetPosition(
          start: const Duration(seconds: 58),
          deltaRadians: math.pi * 2,
          duration: const Duration(minutes: 1),
        ),
        const Duration(minutes: 1),
      );
    });

    test('jog seek previews preserve sub-millisecond platter movement', () {
      final result = DjConsoleJogSeekPolicy.jogSeekPreviewPosition(
        start: const Duration(seconds: 20),
        accumulatedRadians: math.pi / 180,
        duration: const Duration(minutes: 3),
      );
      expect(result.inMicroseconds, 20000000 + 5000);
    });

    test('jog seek previews clamp at exact microsecond track boundaries', () {
      expect(
        DjConsoleJogSeekPolicy.jogSeekPreviewPosition(
          start: const Duration(microseconds: 500),
          accumulatedRadians: -math.pi * 2,
          duration: const Duration(minutes: 1),
        ),
        Duration.zero,
      );
      expect(
        DjConsoleJogSeekPolicy.jogSeekPreviewPosition(
          start: const Duration(seconds: 59),
          accumulatedRadians: math.pi * 2,
          duration: const Duration(minutes: 1),
        ),
        const Duration(minutes: 1),
      );
    });

    test('normalizes angle wrap across the -pi/pi boundary', () {
      expect(
        DjConsoleJogSeekPolicy.normalizedAngleDelta(-math.pi * 1.9),
        closeTo(math.pi * 0.1, 0.000001),
      );
    });


    test('one revolution per 1.8 seconds maps to forward 1x velocity', () {
      expect(
        DjConsoleJogSeekPolicy.scratchVelocity(
          deltaRadians: math.pi * 2,
          elapsed: const Duration(milliseconds: 1800),
        ),
        closeTo(1.0, 0.000001),
      );
    });

    test('reverse platter movement maps to negative velocity', () {
      expect(
        DjConsoleJogSeekPolicy.scratchVelocity(
          deltaRadians: -math.pi,
          elapsed: const Duration(milliseconds: 900),
        ),
        closeTo(-1.0, 0.000001),
      );
    });

    test('faster platter movement preserves signed velocity up to 4x', () {
      expect(
        DjConsoleJogSeekPolicy.scratchVelocity(
          deltaRadians: math.pi * 2,
          elapsed: const Duration(milliseconds: 450),
        ),
        closeTo(4.0, 0.000001),
      );
    });

    test('invalid timing fails closed and over-range touch speed is bounded', () {
      expect(
        DjConsoleJogSeekPolicy.scratchVelocity(
          deltaRadians: math.pi,
          elapsed: Duration.zero,
        ),
        isNull,
      );
      expect(
        DjConsoleJogSeekPolicy.scratchVelocity(
          deltaRadians: math.pi * 2,
          elapsed: const Duration(milliseconds: 400),
        ),
        closeTo(4.0, 0.000001),
      );
      expect(
        DjConsoleJogSeekPolicy.scratchVelocity(
          deltaRadians: double.infinity,
          elapsed: const Duration(seconds: 1),
        ),
        isNull,
      );
    });

    test('non-finite input cannot produce an invalid target', () {
      expect(
        DjConsoleJogSeekPolicy.targetPosition(
          start: const Duration(seconds: 12),
          deltaRadians: double.nan,
          duration: const Duration(minutes: 1),
        ),
        const Duration(seconds: 12),
      );
    });
  });
}
