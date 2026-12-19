import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/dj_engine.dart';

void main() {
  test('starts with incoming low-band duck and neutral outgoing curve', () {
    final blend = DjAutomaticEqBlend.plan(progress: 0.0)!;
    expect(blend.outgoingGainsDb, [0.0, 0.0, 0.0]);
    expect(blend.incomingGainsDb[0], closeTo(-1.2, 0.001));
    expect(blend.incomingGainsDb[1], closeTo(-0.6, 0.001));
    expect(blend.incomingGainsDb[2], closeTo(0.3, 0.001));
  });

  test('hands the low end to the incoming deck smoothly at midpoint', () {
    final blend = DjAutomaticEqBlend.plan(progress: 0.5)!;
    expect(blend.outgoingGainsDb[0], closeTo(-1.0, 0.001));
    expect(blend.incomingGainsDb[0], closeTo(-0.6, 0.001));
    expect(blend.incomingGainsDb[1], greaterThan(0.0));
    expect(blend.outgoingGainsDb[1], lessThan(0.0));
  });

  test('returns both transition curves to neutral incoming at completion', () {
    final blend = DjAutomaticEqBlend.plan(progress: 1.0)!;
    expect(blend.outgoingGainsDb, [-2.0, -0.8, -0.3]);
    expect(blend.incomingGainsDb, [0.0, 0.0, 0.0]);
  });

  test('clamps bass duck and rejects invalid progress or non-finite inputs', () {
    expect(DjAutomaticEqBlend.plan(progress: 0.5, incomingBassDuckDb: -30)!
        .incomingGainsDb[0], greaterThanOrEqualTo(-6.0));
    expect(DjAutomaticEqBlend.plan(progress: -0.1), isNull);
    expect(DjAutomaticEqBlend.plan(progress: 1.1), isNull);
    expect(DjAutomaticEqBlend.plan(progress: double.nan), isNull);
    expect(DjAutomaticEqBlend.plan(progress: 0.5, incomingBassDuckDb: double.nan), isNull);
  });

  test('keeps every band within the native temporary EQ limits', () {
    for (var step = 0; step <= 100; step++) {
      final blend = DjAutomaticEqBlend.plan(progress: step / 100)!;
      for (final gain in [...blend.outgoingGainsDb, ...blend.incomingGainsDb]) {
        expect(gain, inInclusiveRange(-6.0, 6.0));
      }
    }
    expect(DjAutomaticEqBlend.centersHz, [80.0, 1000.0, 10000.0]);
  });
}
