import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/dj_engine/intelligence/dj_automatic_fx_plan.dart';

void main() {
  DjTrackProfile profile(String id, {double confidence = 0.9}) =>
      DjTrackProfile(songId: id, analysisConfidence: confidence);

  group('DjAutomaticFxPlan', () {
    test('selects a real outgoing echo for a confident outro-intro handoff', () {
      final plan = DjAutomaticFxPlan.plan(
        transitionKind: DjTransitionKind.outroIntro,
        outgoing: profile('out'),
        incoming: profile('in'),
        enabled: true,
      );

      expect(plan, isNotNull);
      expect(plan!.mode, 1);
      expect(plan.onIncomingDeck, isFalse);
      expect(plan.startProgress, lessThan(plan.endProgress));
      expect(plan.wet, inInclusiveRange(0, 0.7));
      expect(plan.feedback, inInclusiveRange(0, 0.65));
    });

    test('selects incoming phaser and flanger only for their musical plans', () {
      final phrase = DjAutomaticFxPlan.plan(
        transitionKind: DjTransitionKind.phraseBlend,
        outgoing: profile('out'),
        incoming: profile('in'),
        enabled: true,
      );
      final energy = DjAutomaticFxPlan.plan(
        transitionKind: DjTransitionKind.energyBridge,
        outgoing: profile('out'),
        incoming: profile('in'),
        enabled: true,
      );

      expect(phrase?.mode, 3);
      expect(phrase?.onIncomingDeck, isTrue);
      expect(energy?.mode, 2);
      expect(energy?.onIncomingDeck, isTrue);
    });

    test('does not decorate safe, disabled, or low-confidence transitions', () {
      expect(
        DjAutomaticFxPlan.plan(
          transitionKind: DjTransitionKind.safeCrossfade,
          outgoing: profile('out'),
          incoming: profile('in'),
          enabled: true,
        ),
        isNull,
      );
      expect(
        DjAutomaticFxPlan.plan(
          transitionKind: DjTransitionKind.outroIntro,
          outgoing: profile('out'),
          incoming: profile('in'),
          enabled: false,
        ),
        isNull,
      );
      expect(
        DjAutomaticFxPlan.plan(
          transitionKind: DjTransitionKind.phraseBlend,
          outgoing: profile('out', confidence: 0.5),
          incoming: profile('in'),
          enabled: true,
        ),
        isNull,
      );
    });
  });
}
