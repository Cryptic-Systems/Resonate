/// Flutter-side interruption/fade bookkeeping (not user preferences).
///
/// Preferences live in [AudioFocusSettings]. Android's authoritative focus
/// requests, callbacks, and automatic-resume decisions are owned by the native
/// Media3 service and [Media3AudioFocusPolicy]. This runtime remains for
/// Flutter-side fade ownership and compatibility tests; its clock is not the
/// native focus-loss clock.
class FocusInterruptionRuntime {
  /// True while system asked us to duck (notification / nav / transient).
  bool isDucked = false;

  /// Focus returned during a crossfade; defer gain restoration until handoff ends.
  bool unduckPendingAfterCrossfade = false;

  /// When exclusive focus was lost (call / other media) — long-call gate.
  DateTime? focusLostAt;

  int resumeGeneration = 0;

  /// Invalidates an in-flight unduck only when a newer focus event arrives.
  /// Transport commands may cancel volume fades, but must not strand the
  /// engine at the temporary duck gain after focus has already returned.
  int focusEventGeneration = 0;

  int noteFocusEvent() => ++focusEventGeneration;

  bool ownsFocusEventGeneration(int generation) =>
      focusEventGeneration == generation;

  /// Computes the final player gain after a transient duck ends.
  /// Sleep-timer fading remains in force while the interruption is cleared.
  double unduckRestoreGain({
    required double preampScale,
    required double sleepFadeScale,
  }) => (preampScale * sleepFadeScale).clamp(0.0, 1.0).toDouble();

  /// Only the current focus event may finish an unduck, and never mid-handoff.
  bool canFinalizeUnduck(
    int generation, {
    required bool transitionLive,
  }) => ownsFocusEventGeneration(generation) && !transitionLive;

  static const double duckLevel = 0.32;
  static const int duckFadeMs = 180;
  static const Duration levelThreeAutoResumeWindow = Duration(seconds: 30);
  static const Duration levelFourAutoResumeWindow = Duration(minutes: 3);

  /// Retained for compatibility with older callers; Level 4 is the longest
  /// automatic-resume window, not a shared threshold for every level.
  static const Duration autoResumeMaxFocusLoss = levelFourAutoResumeWindow;

  int bumpResumeGeneration() => ++resumeGeneration;

  bool ownsResumeGeneration(int generation) => resumeGeneration == generation;

  void markFocusLost([DateTime? at]) {
    focusLostAt = at ?? DateTime.now();
  }

  void clearFocusLost() {
    focusLostAt = null;
  }

  /// Whether a transient focus interruption remains eligible for auto-resume.
  /// Levels 1/2 and disabled automation always require explicit user resume.
  /// Level 3 allows 30 seconds; Level 4 allows 3 minutes. Permanent focus loss
  /// must be rejected by the caller before consulting this duration gate.
  bool mayAutoResume({
    DateTime? now,
    bool automationEnabled = true,
    int level = 4,
  }) {
    final lost = focusLostAt;
    if (lost == null) return true;
    if (!automationEnabled || level < 3 || level > 4) return false;
    final window = level == 3
        ? levelThreeAutoResumeWindow
        : levelFourAutoResumeWindow;
    final elapsed = (now ?? DateTime.now()).difference(lost);
    return !elapsed.isNegative && elapsed <= window;
  }

  void markDucked() {
    isDucked = true;
  }

  void clearDucked() {
    isDucked = false;
  }

  void requestUnduckAfterCrossfade() {
    unduckPendingAfterCrossfade = true;
  }

  void clearUnduckPending() {
    unduckPendingAfterCrossfade = false;
  }
}
