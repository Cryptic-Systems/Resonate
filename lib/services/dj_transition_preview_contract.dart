import '../dj_engine/core/dj_types.dart';

/// Describes what the isolated preview renderer actually executes.
/// Unsupported strategies deliberately fall back to the reference envelope.
abstract final class DjTransitionPreviewContract {
  /// Canonical names accepted by both Dart and the native preview boundary.
  static const Set<String> supportedStrategyNames = <String>{
    'outroIntro', 'phraseBlend', 'breakdownDrop',
    'beatBlend', 'energyBridge', 'safeCrossfade',
  };

  static bool supportsStrategyName(String strategy) =>
      supportedStrategyNames.contains(strategy);
  static bool executesSelectedStrategy(DjTransitionKind kind) =>
      kind == DjTransitionKind.breakdownDrop;

  static String modeLabelFor(DjTransitionKind kind) =>
      executesSelectedStrategy(kind) ? 'Breakdown-drop preview' : 'Selected-curve reference blend';

  static String disclosureFor(
    DjTransitionKind kind, {
    bool sfxEnabled = false,
  }) {
    final sfx = sfxEnabled
        ? ' The selected verified catalogue SFX is triggered inside the blend with its own fade envelope.'
        : ' Transition SFX is not applied unless you select one.';
    if (executesSelectedStrategy(kind)) {
      return 'This audition applies the breakdown-drop gain envelope. '
          'The global crossfade curve is not applied to this dedicated envelope. '
          'Bass swapping, beat/phrase alignment, and tempo/pitch adjustments '
          'are not applied.' + sfx;
    }
    return 'The selected ' + kind.name + ' strategy is not yet rendered. '
        'This audition uses an equal-power reference blend; bass swapping, '
        'beat/phrase alignment, and tempo/pitch adjustments are not applied.' + sfx;
  }

  static String startedStatusFor(
    DjTransitionKind kind, {
    bool sfxEnabled = false,
  }) =>
      (executesSelectedStrategy(kind)
          ? 'Breakdown-drop preview started with its delayed incoming-deck envelope.'
          : 'Reference blend started using your selected crossfade curve. ' + kind.name + ' is not yet implemented in preview.') +
      (sfxEnabled ? ' The selected SFX is synchronized to the blend and its tail is allowed to finish.' : '');
}
