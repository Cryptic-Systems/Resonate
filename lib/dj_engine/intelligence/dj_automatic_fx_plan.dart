import '../core/dj_types.dart';

/// A restrained real-time effect cue selected only for a confident musical
/// transition. The effect is applied to one identity-bound physical deck.
class DjAutomaticFxPlan {
  const DjAutomaticFxPlan({
    required this.mode,
    required this.onIncomingDeck,
    required this.startProgress,
    required this.endProgress,
    required this.wet,
    required this.feedback,
    required this.delayMs,
    required this.rateHz,
    required this.reason,
  });

  /// Native Media3 processor modes: 1 echo, 2 flanger, 3 phaser.
  final int mode;
  final bool onIncomingDeck;
  final double startProgress;
  final double endProgress;
  final double wet;
  final double feedback;
  final double delayMs;
  final double rateHz;
  final String reason;

  static DjAutomaticFxPlan? plan({
    required DjTransitionKind? transitionKind,
    required DjTrackProfile? outgoing,
    required DjTrackProfile? incoming,
    required bool enabled,
  }) {
    if (!enabled ||
        transitionKind == null ||
        outgoing == null ||
        incoming == null ||
        !outgoing.analysisConfidence.isFinite ||
        !incoming.analysisConfidence.isFinite ||
        outgoing.analysisConfidence < 0.68 ||
        incoming.analysisConfidence < 0.68) {
      return null;
    }

    switch (transitionKind) {
      case DjTransitionKind.outroIntro:
        return const DjAutomaticFxPlan(
          mode: 1,
          onIncomingDeck: false,
          startProgress: 0.62,
          endProgress: 0.94,
          wet: 0.22,
          feedback: 0.26,
          delayMs: 240,
          rateHz: 0.25,
          reason: 'confident_outro_echo_tail',
        );
      case DjTransitionKind.breakdownDrop:
        return const DjAutomaticFxPlan(
          mode: 1,
          onIncomingDeck: false,
          startProgress: 0.56,
          endProgress: 0.92,
          wet: 0.20,
          feedback: 0.22,
          delayMs: 220,
          rateHz: 0.22,
          reason: 'breakdown_to_drop_echo',
        );
      case DjTransitionKind.phraseBlend:
        return const DjAutomaticFxPlan(
          mode: 3,
          onIncomingDeck: true,
          startProgress: 0.24,
          endProgress: 0.76,
          wet: 0.14,
          feedback: 0,
          delayMs: 280,
          rateHz: 0.22,
          reason: 'phrase_blend_phaser',
        );
      case DjTransitionKind.energyBridge:
        return const DjAutomaticFxPlan(
          mode: 2,
          onIncomingDeck: true,
          startProgress: 0.30,
          endProgress: 0.78,
          wet: 0.16,
          feedback: 0.10,
          delayMs: 80,
          rateHz: 0.32,
          reason: 'energy_bridge_flanger',
        );
      case DjTransitionKind.beatBlend:
      case DjTransitionKind.safeCrossfade:
        return null;
    }
  }
}
