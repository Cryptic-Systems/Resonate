import '../dj_engine/core/dj_types.dart';

/// Describes the exact behaviour currently executed by Transition Studio's
/// isolated Media3 audition path. Keep this explicit until preview and export
/// share the same transition execution contract.
abstract final class DjTransitionPreviewContract {
  static const String modeLabel = 'Equal-power reference blend';

  static String disclosureFor(DjTransitionKind selectedKind) =>
      'The audio audition currently plays the selected track sections with '
      'an equal-power volume ramp. It does not execute the selected '
      '${selectedKind.name} strategy, bass ducking, transition SFX, or '
      'tempo/pitch adjustments. Do not treat this as a faithful preview of '
      'the selected transition yet.';

  static String startedStatusFor(DjTransitionKind selectedKind) =>
      'Reference audio started using an equal-power blend. The selected '
      '${selectedKind.name} strategy and its transition-specific processing '
      'are not applied in this audition.';
}
