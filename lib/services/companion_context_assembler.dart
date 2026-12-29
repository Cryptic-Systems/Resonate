/// Privacy-minimal, provider-neutral context for Companion.
///
/// This file deliberately does not read providers, call a model, persist
/// consent, or perform actions. App integration must pass a reviewed snapshot
/// and obtain the relevant consent before including any user data in a model
/// request.
class CompanionContextInput {
  final String? currentTrackTitle;
  final String? currentTrackArtist;
  final bool? isPlaying;
  final int? playbackPositionSeconds;
  final int? trackDurationSeconds;
  final int? queueLength;
  final String? repeatMode;
  final bool? shuffleEnabled;
  final String? activeMode;
  final bool? crossfadeEnabled;
  final String? equalizerPreset;
  final double? playbackSpeed;
  final double? playbackPitch;
  final bool? normalizationEnabled;
  final double? targetLoudness;
  final bool? sleepTimerActive;
  final int? sleepTimerRemainingSeconds;
  final int? librarySongCount;
  final int? favoriteCount;
  final bool? localIntelligenceEnabled;
  final String? localIntelligenceAutonomy;
  final String? listeningSessionSummary;

  const CompanionContextInput({
    this.currentTrackTitle,
    this.currentTrackArtist,
    this.isPlaying,
    this.playbackPositionSeconds,
    this.trackDurationSeconds,
    this.queueLength,
    this.repeatMode,
    this.shuffleEnabled,
    this.activeMode,
    this.crossfadeEnabled,
    this.equalizerPreset,
    this.playbackSpeed,
    this.playbackPitch,
    this.normalizationEnabled,
    this.targetLoudness,
    this.sleepTimerActive,
    this.sleepTimerRemainingSeconds,
    this.librarySongCount,
    this.favoriteCount,
    this.localIntelligenceEnabled,
    this.localIntelligenceAutonomy,
    this.listeningSessionSummary,
  });
}

/// Explicit per-request data disclosure. All user-data categories default off.
///
/// This is a policy input, not persisted consent and not a permission grant.
/// The future model integration must obtain consent through a separate,
/// user-facing flow before constructing an enabled instance.
class CompanionContextDisclosure {
  final bool currentTrackMetadata;
  final bool playbackState;
  final bool activeMode;
  final bool audioConfiguration;
  final bool sleepTimerState;
  final bool libraryCounts;
  final bool localIntelligenceState;
  final bool listeningSessionSummary;

  const CompanionContextDisclosure({
    this.currentTrackMetadata = false,
    this.playbackState = false,
    this.activeMode = false,
    this.audioConfiguration = false,
    this.sleepTimerState = false,
    this.libraryCounts = false,
    this.localIntelligenceState = false,
    this.listeningSessionSummary = false,
  });
}

class CompanionContextSnapshot {
  final CompanionContextInput _input;

  const CompanionContextSnapshot._(this._input);

  /// Returns only fields individually permitted for this request.
  ///
  /// No file paths, song IDs, listening-event records, artist-frequency
  /// history, permission tokens, or raw diagnostics are included.
  Map<String, Object?> toModelPayload({
    CompanionContextDisclosure disclosure = const CompanionContextDisclosure(),
  }) {
    final payload = <String, Object?>{
      'schemaVersion': 1,
      'application': 'Resonate',
    };

    if (disclosure.currentTrackMetadata) {
      _putNonEmpty(payload, 'currentTrackTitle', _input.currentTrackTitle);
      _putNonEmpty(payload, 'currentTrackArtist', _input.currentTrackArtist);
    }
    if (disclosure.playbackState) {
      _put(payload, 'isPlaying', _input.isPlaying);
      _putNonNegative(payload, 'playbackPositionSeconds', _input.playbackPositionSeconds);
      _putNonNegative(payload, 'trackDurationSeconds', _input.trackDurationSeconds);
      _putNonNegative(payload, 'queueLength', _input.queueLength);
      _putNonEmpty(payload, 'repeatMode', _input.repeatMode);
      _put(payload, 'shuffleEnabled', _input.shuffleEnabled);
    }
    if (disclosure.activeMode) {
      _putNonEmpty(payload, 'activeMode', _input.activeMode);
    }
    if (disclosure.audioConfiguration) {
      _put(payload, 'crossfadeEnabled', _input.crossfadeEnabled);
      _putNonEmpty(payload, 'equalizerPreset', _input.equalizerPreset);
      _putFinite(payload, 'playbackSpeed', _input.playbackSpeed);
      _putFinite(payload, 'playbackPitch', _input.playbackPitch);
      _put(payload, 'normalizationEnabled', _input.normalizationEnabled);
      _putFinite(payload, 'targetLoudness', _input.targetLoudness);
    }
    if (disclosure.sleepTimerState) {
      _put(payload, 'sleepTimerActive', _input.sleepTimerActive);
      _putNonNegative(
        payload,
        'sleepTimerRemainingSeconds',
        _input.sleepTimerRemainingSeconds,
      );
    }
    if (disclosure.libraryCounts) {
      _putNonNegative(payload, 'librarySongCount', _input.librarySongCount);
      _putNonNegative(payload, 'favoriteCount', _input.favoriteCount);
    }
    if (disclosure.localIntelligenceState) {
      _put(payload, 'localIntelligenceEnabled', _input.localIntelligenceEnabled);
      _putNonEmpty(
        payload,
        'localIntelligenceAutonomy',
        _input.localIntelligenceAutonomy,
      );
    }
    if (disclosure.listeningSessionSummary) {
      _putNonEmpty(
        payload,
        'listeningSessionSummary',
        _input.listeningSessionSummary,
      );
    }
    return Map.unmodifiable(payload);
  }

  static void _put(Map<String, Object?> target, String key, Object? value) {
    if (value != null) target[key] = value;
  }

  static void _putNonEmpty(
    Map<String, Object?> target,
    String key,
    String? value,
  ) {
    final normalized = value?.trim();
    if (normalized != null && normalized.isNotEmpty) {
      target[key] = normalized;
    }
  }

  static void _putFinite(Map<String, Object?> target, String key, double? value) {
    if (value != null && value.isFinite) target[key] = value;
  }

  static void _putNonNegative(
    Map<String, Object?> target,
    String key,
    int? value,
  ) {
    if (value != null && value >= 0) target[key] = value;
  }
}

class CompanionContextAssembler {
  const CompanionContextAssembler();

  CompanionContextSnapshot assemble(CompanionContextInput input) {
    return CompanionContextSnapshot._(input);
  }
}
