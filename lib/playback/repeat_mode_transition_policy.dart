/// Decides whether a repeat-mode change may invalidate automatic playback work.
///
/// A completed Media3 crossfade has already transferred audible ownership to
/// the incoming deck. Its provider finalizer must be allowed to finish; cancelling
/// it in the brief native-to-Flutter state propagation window can disturb the
/// newly promoted item.
class RepeatModeTransitionPolicy {
  const RepeatModeTransitionPolicy._();

  static bool isMedia3HandoffPromoted({
    required bool media3SessionActive,
    required String? crossfadeStatus,
    required String? preloadedSongId,
    required String? outgoingSongId,
    required String? media3CurrentSongId,
  }) {
    if (!media3SessionActive) return false;
    return crossfadeStatus == 'completed' ||
        (preloadedSongId != null &&
            preloadedSongId != outgoingSongId &&
            media3CurrentSongId == preloadedSongId);
  }

  static bool shouldCancelAutomaticWork({
    required bool transitionActive,
    required bool repeatSelfFadeInProgress,
    required bool media3HandoffPromoted,
  }) =>
      transitionActive && !repeatSelfFadeInProgress && !media3HandoffPromoted;

  /// Rejects a delayed completion snapshot from the physical deck that was
  /// retired by the most recently committed crossfade. Track IDs alone cannot
  /// distinguish Repeat One occurrences because both copies share the same ID.
  static bool shouldIgnoreRetiredDeckCompletion({
    required bool isCompleted,
    required String? retiredDeckId,
    required String? retiredSongId,
    required String? eventDeckId,
    required String? eventSongId,
  }) {
    if (!isCompleted) return false;
    final retiredDeck = retiredDeckId?.trim();
    final eventDeck = eventDeckId?.trim();
    final retiredSong = retiredSongId?.trim();
    final eventSong = eventSongId?.trim();
    return retiredDeck != null && retiredDeck.isNotEmpty &&
        eventDeck == retiredDeck &&
        retiredSong != null && retiredSong.isNotEmpty &&
        eventSong == retiredSong;
  }

  /// Repeat One uses the standby deck only when crossfade is enabled. With
  /// crossfade disabled, the active deck's native loop mode remains in charge.
  static bool shouldScheduleAutomaticSelfCrossfade({
    required bool repeatOne,
  }) => repeatOne;
}
