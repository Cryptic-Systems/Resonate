import '../models/song.dart';
import 'playback_backend.dart';
import 'playback_observation_source.dart';
import 'media3_provider_state_bridge.dart';

/// A provider-facing playback session.
///
/// Observations and commands belong to the same session so the provider cannot
/// combine state from one playback engine with transport commands sent to
/// another. Production selection requires parity for the responsibilities
/// routed through this contract; remaining device-validation requirements are
/// tracked separately in the Media3 execution plan.
abstract interface class PlaybackEngineSession
    implements PlaybackObservationSource {
  /// Immutable, reconciled snapshots from the same backend that receives this
  /// session's commands. Consumers must not combine this with another player.
  Stream<Media3ProviderState> get stateStream;
  Future<void> start();
  List<Song> get queue;

  /// Synchronous snapshot of the same engine that receives transport commands.
  /// These values are reconciled from backend state; they are never optimistic.
  Song? get currentSong;
  int? get queueIndex;
  bool get isPlaying;
  Duration get position;
  Duration get bufferedPosition;
  Duration? get duration;
  bool get isBuffering;
  /// Native A/B crossfade lifecycle, including standby decode failures.
  String get crossfadeStatus;
  bool get isCompleted;
  bool get isReady;
  bool get hasError;
  String? get error;
  double get volume;
  double get playbackSpeed;
  PlaybackQueueRepeatMode get repeatMode;
  bool get shuffleModeEnabled;

  /// Emits the active native audio session, including changes at deck handoff.
  /// A null value means the backend has no active session to attach DSP to.
  Stream<int?> get audioSessionIdStream;

  Future<void> loadQueue(List<Song> songs, {int startIndex = 0});
  Future<void> synchronizeQueue(List<Song> songs);
  Future<void> clearQueue();
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> next();
  Future<void> previous();
  Future<void> setPlaybackSpeed(double speed);
  Future<void> setDeckPlaybackSpeeds({
    required double activeSpeed,
    required double standbySpeed,
  });
  Future<void> setDeckEqOverlay({
    required String deck,
    required List<double> centersHz,
    required List<double> gainsDb,
  });
  Future<void> clearDeckEqOverlay({required String deck});
  Future<void> setVolume(double value);

  /// Enables or disables focus requests from this session's active Media3 deck.
  /// Disable only after another playback owner has explicitly taken over focus.
  Future<void> setAudioFocusHandling(bool enabled);
  Future<void> setGainFactors({
    double? trackLevel,
    double? preamp,
    double? sleepFade,
    double? focusDuck,
  });
  Future<void> setRepeatMode(PlaybackQueueRepeatMode mode);
  Future<void> setShuffleMode(bool enabled);

  Future<void> preloadNext(
    Song song, {
    int? queueIndex,
    Duration startPosition = Duration.zero,
  });
  Future<void> crossfade({required Duration duration});
  Future<void> cancelCrossfade();

  Future<void> dispose();
}


/// Explicit capability for the persistent independent A/B DJ deck session.
abstract interface class PlaybackDjDeckSession {
  Future<void> enableDjDualDeckMode();
  Future<void> disableDjDualDeckMode();
  Future<void> setDjCrossfader(double position);
  Future<void> setDjDeckChannelGain({required String deckId, required double gain});
  Future<void> loadDjDeck(String deckId, List<Song> songs, {int startIndex = 0});
  Future<void> playDjDeck(String deckId);
  Future<void> pauseDjDeck(String deckId);
  Future<void> clearDjDeck(String deckId);
  Future<void> setDjDeckPlaybackParameters({
    required String deckId,
    required double speed,
    required double pitch,
  });
  Future<void> seekDjDeck({
    required String deckId,
    required Duration position,
    required String expectedMediaId,
  });
  Future<void> setDjDeckEq({
    required String deckId,
    required List<double> gainsDb,
  });
  Future<void> clearDjDeckEq({required String deckId});
  Future<void> setDjDeckFilter({required String deckId, required int type, required double cutoffHz});
  Future<void> setDjDeckLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required String expectedMediaId,
  });
  Future<void> clearDjDeckLoop({required String deckId});
  Future<void> setAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
    required int mode,
    required double wet,
    required double feedback,
    required double delayMs,
    required double rateHz,
  });
  Future<void> clearAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
  });
}

/// Optional readiness handshake for native continuous-PCM scratch.
abstract interface class PlaybackDjScratchReadinessSession {
  Future<bool> isDjScratchControlReady({
    required String deckId,
    required String expectedMediaId,
  });
}

/// Optional physical-deck scratch control capability.
abstract interface class PlaybackDjScratchSession {
  Future<void> setDjScratchControl({
    required String deckId,
    required String expectedMediaId,
    required bool active,
    required double velocity,
    required Duration anchor,
  });
}

/// Optional native lifecycle for the continuous-PCM scratch release handoff.
/// The UI must not invoke this until an active scratch gesture has actually
/// driven the PCM cursor; capture/transfer alone is not a scratch operation.
abstract interface class PlaybackDjScratchReleaseSession {
  Future<bool> isDjScratchReleaseInFlight({
    required String deckId,
    required String expectedMediaId,
  });
  Future<Duration?> getDjScratchCursor({
    required String deckId,
    required String expectedMediaId,
  });
  Future<void> beginDjScratchReleaseCapture({
    required String deckId,
    required String expectedMediaId,
  });
  Future<void> transferDjScratchReleaseTail({
    required String deckId,
    required String expectedMediaId,
  });
  Future<void> requestDjScratchRelease({
    required String deckId,
    required String expectedMediaId,
    required Duration cursor,
  });
  Future<void> abortDjScratchReleaseCapture();
}

/// Optional read-only identity for reconnecting to a native queue that
/// outlived the Flutter Activity/engine. It allows the provider to reconcile
/// its persisted queue without replacing an already-playing native item.
abstract interface class PlaybackNativeQueueSnapshotSession {
  String? get nativeMediaId;
  bool get hasNativeQueue;
}

/// Optional native telemetry and transport for an isolated Transition Studio audition.
abstract interface class PlaybackTransitionPreviewTelemetrySession {
  Stream<Map<String, Object?>> get transitionPreviewStates;
  Future<void> pauseTransitionPreview();
  Future<void> resumeTransitionPreview();
  Future<void> seekTransitionPreview(Duration position);
}

/// Optional explicit snapshot refresh for lifecycle/focus reconciliation.
abstract interface class PlaybackStateRefreshSession {
  Future<void> refreshState();
}

/// Optional session-level playback-pitch control.
abstract interface class PlaybackPitchSession {
  Future<void> setPlaybackPitch(double pitch);
}

/// Optional atomic speed/pitch control for independent logical DJ decks.
abstract interface class PlaybackDeckParametersSession {
  Future<void> setDeckPlaybackParameters({
    required double activeSpeed,
    required double activePitch,
    required double standbySpeed,
    required double standbyPitch,
  });
}


/// Capability adapter for consumers that hold the common session contract.
/// This keeps pitch optional for non-Media3 sessions while avoiding reliance
/// on flow promotion across unrelated interface types in older Dart analyzers.
extension PlaybackEngineSessionPitch on PlaybackEngineSession {
  Future<void> setPlaybackPitch(double pitch) {
    final session = this;
    if (session is PlaybackPitchSession) {
      return (session as PlaybackPitchSession).setPlaybackPitch(pitch);
    }
    throw UnsupportedError(
      'The active playback session does not support pitch changes.',
    );
  }
}
