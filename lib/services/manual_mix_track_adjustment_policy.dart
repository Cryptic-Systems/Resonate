/// Supported bounds for occurrence-level gain and playback-rate edits.
abstract final class ManualMixTrackAdjustmentPolicy {
  static const double minGainDb = -60;
  static const double maxGainDb = 12;
  static const double minPlaybackRate = 0.5;
  static const double maxPlaybackRate = 2;

  static bool isValid({
    required double gainDb,
    required double playbackRate,
  }) =>
      gainDb.isFinite &&
      gainDb >= minGainDb &&
      gainDb <= maxGainDb &&
      playbackRate.isFinite &&
      playbackRate >= minPlaybackRate &&
      playbackRate <= maxPlaybackRate;
}
