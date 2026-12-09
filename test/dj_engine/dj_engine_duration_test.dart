import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/dj_engine.dart';

void main() {
  test('public engine facade preserves a long requested blend by default', () {
    const outgoing = DjTrackProfile(
      songId: 'outgoing',
      durationMs: 240000,
      analysisConfidence: 0.92,
    );
    const incoming = DjTrackProfile(
      songId: 'incoming',
      durationMs: 220000,
      analysisConfidence: 0.92,
    );

    const engine = DjEngine();
    final plan = engine.planTransition(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 180000,
      preferredDurationMs: 30000,
    );

    expect(plan.fallback, isFalse);
    expect(plan.candidate.durationMs, 30000);
    expect(plan.steps.last.action, 'complete_transition');
    expect(plan.steps.last.atMs, 30000);
  });
}
