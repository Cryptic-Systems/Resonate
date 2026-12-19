import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/dj_engine.dart';

void main() {
  const corrector = DjBeatDriftCorrector();

  test('ignores small phase jitter', () {
    expect(
      corrector.decide(driftMs: 12, bpm: 120, baseSpeed: 1.0),
      isNull,
    );
  });

  test('gently slows an incoming track that is ahead', () {
    final decision = corrector.decide(
      driftMs: 45,
      bpm: 120,
      baseSpeed: 1.0,
    );

    expect(decision, isNotNull);
    expect(decision!.speed, lessThan(1.0));
    expect(decision.speed, greaterThan(0.99));
    expect(decision.holdMs, 650);
  });

  test('gently speeds up an incoming track that is behind', () {
    final decision = corrector.decide(
      driftMs: -45,
      bpm: 120,
      baseSpeed: 1.0,
    );

    expect(decision, isNotNull);
    expect(decision!.speed, greaterThan(1.0));
    expect(decision.speed, lessThan(1.01));
  });

  test('rejects drift too large for gentle correction', () {
    expect(
      corrector.decide(driftMs: 100, bpm: 120, baseSpeed: 1.0),
      isNull,
    );
  });

  test('rejects invalid tempo', () {
    expect(
      corrector.decide(driftMs: 45, bpm: 30, baseSpeed: 1.0),
      isNull,
    );
    expect(
      corrector.decide(driftMs: 45, bpm: 260, baseSpeed: 1.0),
      isNull,
    );
  });

  test('rejects non-finite tempo and speed inputs', () {
    expect(corrector.decide(driftMs: 45, bpm: double.nan, baseSpeed: 1), isNull);
    expect(corrector.decide(driftMs: 45, bpm: 120, baseSpeed: double.infinity), isNull);
    expect(corrector.decide(driftMs: 45, bpm: 120, baseSpeed: 1, maxCorrectionPercent: double.nan), isNull);
  });

  test('measures signed next-beat phase difference across the two decks', () {
    final drift = corrector.phaseDriftMs(
      outgoingBeatMs: [0, 500, 1000, 1500],
      incomingBeatMs: [0, 455, 955, 1455],
      outgoingPositionMs: 400,
      incomingPositionMs: 400,
    );
    expect(drift, 45); // incoming next beat arrives 45 ms earlier
  });

  test('returns null when a deck has no trustworthy next beat', () {
    expect(corrector.phaseDriftMs(
      outgoingBeatMs: [0, 500, 1000],
      incomingBeatMs: [0, 500],
      outgoingPositionMs: 1100,
      incomingPositionMs: 400,
    ), isNull);
    expect(corrector.phaseDriftMs(
      outgoingBeatMs: [0, 500, 450],
      incomingBeatMs: [0, 500, 1000],
      outgoingPositionMs: 100,
      incomingPositionMs: 100,
    ), isNull);
  });

  test('phase measurement accounts for different deck playback speeds', () {
    final drift = corrector.phaseDriftMs(
      outgoingBeatMs: [0, 500, 1000, 1500],
      incomingBeatMs: [0, 500, 1000, 1500],
      outgoingPositionMs: 400,
      incomingPositionMs: 400,
      outgoingSpeed: 1.0,
      incomingSpeed: 1.01,
    );
    expect(drift, greaterThan(0));
  });

  test('rejects invalid playback speeds for phase measurement', () {
    expect(corrector.phaseDriftMs(
      outgoingBeatMs: [0, 500, 1000],
      incomingBeatMs: [0, 500, 1000],
      outgoingPositionMs: 100,
      incomingPositionMs: 100,
      incomingSpeed: double.nan,
    ), isNull);
  });

  test('preserves a tempo-matched base speed', () {
    final decision = corrector.decide(
      driftMs: -45,
      bpm: 100,
      baseSpeed: 1.08,
    );

    expect(decision, isNotNull);
    expect(decision!.speed, closeTo(1.08648, 0.00001));
  });
}
