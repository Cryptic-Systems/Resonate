import 'dart:async';

import '../models/song.dart';
import 'media3_music_provider_adapter.dart';
import 'media3_playback_runtime.dart';
import 'media3_provider_state_bridge.dart';
import 'playback_backend.dart';
import 'playback_engine_session.dart';

/// Composition root for the Media3 provider migration.
///
/// It owns one serialized runtime and one provider-facing state projection.
/// MusicProvider adopts this session behind its compatibility boundary without
/// constructing multiple clients or listening to native snapshots independently.
/// The app composition root injects it and commits the provider handoff after
/// settings and queue restoration.
class Media3ProviderSession implements PlaybackEngineSession, PlaybackStandbyCueBackend, PlaybackCrossfadeCurveBackend, PlaybackAuxiliaryEffectsBackend, PlaybackVoiceCueBackend, PlaybackPitchSession, PlaybackDeckParametersSession, PlaybackStateRefreshSession, PlaybackTransitionPreviewBackend, PlaybackDjDeckSession, PlaybackDjScratchSession, PlaybackDjScratchReleaseSession, PlaybackDjScratchReadinessSession, PlaybackNativeQueueSnapshotSession, PlaybackAutomaticDjGainBackend, PlaybackAutomaticDjLoopBackend, PlaybackTransitionPreviewTelemetrySession {
  Media3ProviderSession({PlaybackBackend? backend})
      : _runtime = Media3PlaybackRuntime(
          backend ?? Media3MusicProviderAdapter(),
        ) {
    _bridge = Media3ProviderStateBridge(_runtime);
  }

  final Media3PlaybackRuntime _runtime;
  late final Media3ProviderStateBridge _bridge;
  bool _started = false;
  bool _disposed = false;
  double _playbackSpeed = 1.0;
  Future<void>? _startFuture;

  Stream<Media3ProviderState> get states => _bridge.states;

  @override
  Stream<Map<String, Object?>> get transitionPreviewStates => _runtime.transitionPreviewStates;

  @override
  Stream<Media3ProviderState> get stateStream =>
      Stream<Media3ProviderState>.multi((output) {
        // Subscribe before taking the current snapshot. Late consumers such as
        // AudioEffectsProvider must attach to both deck sessions immediately,
        // even if playback is paused and no position ticker event is pending.
        var initialized = false;
        var lastState = current;
        final subscription = states.listen(
          (state) {
            if (!initialized || identical(state, lastState)) return;
            lastState = state;
            output.add(state);
          },
          onError: output.addError,
        );
        lastState = current;
        initialized = true;
        final initial = lastState;
        if (initial.connected ||
            initial.currentSong != null ||
            initial.audioSessionId != null ||
            initial.standbyAudioSessionId != null) {
          output.add(initial);
        }
        output.onCancel = subscription.cancel;
      });

  /// Follows the active Media3 deck so DSP and visualizers can rebind when a
  /// crossfade swaps the active player and its Android audio session.
  @override
  Stream<int?> get audioSessionIdStream => Stream<int?>.multi((output) {
        // Subscribe before taking the initial snapshot. This closes the gap
        // where a deck handoff could occur after reading current.audioSessionId
        // but before the listener is attached, leaving DSP bound to a stale ID.
        var initialized = false;
        int? lastSessionId;
        final subscription = states.listen(
          (state) {
            final nextSessionId = state.audioSessionId;
            if (!initialized) {
              // No initial value has been delivered yet. The snapshot below
              // will supply it; don't let a queued event be emitted ahead of
              // that initial value.
              return;
            }
            if (nextSessionId == lastSessionId) return;
            lastSessionId = nextSessionId;
            output.add(nextSessionId);
          },
          onError: output.addError,
        );
        lastSessionId = current.audioSessionId;
        initialized = true;
        output.add(lastSessionId);
        output.onCancel = subscription.cancel;
      });
  Media3ProviderState get current => _bridge.current;

  @override
  String? get nativeMediaId => current.mediaId;

  @override
  bool get hasNativeQueue => current.connected && current.queueLength > 0;

  @override
  Future<void> refreshState() async {
    await _runtime.refreshState();
    _bridge.refreshFromRuntime();
  }

  // Synchronous reads are projections of the exact state stream that belongs
  // to this command session. MusicProvider can reconcile state without
  // reaching around the session for a second player/observation source.
  @override
  Song? get currentSong => current.currentSong;
  @override
  int? get queueIndex => current.queueIndex;
  @override
  bool get isPlaying => current.isPlaying;
  @override
  Duration get position => current.position;
  @override
  Duration get bufferedPosition => current.bufferedPosition;
  @override
  Duration? get duration => current.duration;
  @override
  bool get isBuffering => current.isBuffering;
  @override
  String get crossfadeStatus => current.crossfadeStatus;
  @override
  bool get isCompleted => current.isCompleted;
  @override
  bool get isReady => current.isReady;
  @override
  bool get hasError => current.hasError;
  @override
  String? get error => current.error;
  @override
  double get volume => current.volume;
  @override
  PlaybackQueueRepeatMode get repeatMode => switch (current.repeatMode) {
        'one' => PlaybackQueueRepeatMode.one,
        'all' => PlaybackQueueRepeatMode.all,
        _ => PlaybackQueueRepeatMode.off,
      };
  @override
  bool get shuffleModeEnabled => current.shuffleModeEnabled;

  /// Read-only observation streams retained for UI consumers that need the
  /// active player's position, duration, and transport state. Values are
  /// projected from reconciled Media3 snapshots; they never issue commands.
  Stream<T> _observationStream<T>(T Function(Media3ProviderState) select) =>
      Stream<T>.multi((output) {
        // Subscribe first, then publish the current reconciled snapshot. The
        // bridge uses an asynchronous broadcast controller, so any already
        // queued state event follows this initial value rather than overtaking
        // it. Late UI subscribers therefore receive a usable value immediately.
        final subscription = states.listen(
          (state) => output.add(select(state)),
          onError: output.addError,
        );
        output.add(select(current));
        output.onCancel = subscription.cancel;
      });

  @override
  Stream<Duration> get positionStream =>
      _observationStream((state) => state.position);
  @override
  Stream<Duration> get bufferedPositionStream =>
      _observationStream((state) => state.bufferedPosition);
  @override
  Stream<Duration?> get durationStream =>
      _observationStream((state) => state.duration);
  @override
  Stream<bool> get playingStream =>
      _observationStream((state) => state.isPlaying);
  @override
  Stream<bool> get bufferingStream =>
      _observationStream((state) => state.isBuffering);
  @override
  Stream<bool> get completedStream =>
      _observationStream((state) => state.isCompleted);

  @override
  List<Song> get queue => _runtime.queue;

  /// Connects the backend before publishing its initial reconciled state.
  /// Safe to call repeatedly; the runtime and bridge both make startup
  /// idempotent.
  @override
  Future<void> start() {
    // Preserve the Future-based contract: callers observe disposed startup
    // as an asynchronous StateError rather than a synchronous throw.
    if (_disposed) {
      return Future<void>.error(
        StateError('Media3ProviderSession is disposed.'),
      );
    }
    if (_started) return Future<void>.value();
    final pending = _startFuture;
    if (pending != null) return pending;

    // Publish the in-flight future before yielding. Concurrent owners must
    // share one connection attempt instead of serially reconnecting the
    // backend and racing bridge initialization.
    final starting = _startOnce();
    _startFuture = starting;
    return starting;
  }

  Future<void> _startOnce() async {
    try {
      await _runtime.connect();
      _ensureAlive();
      await _bridge.start();
      _ensureAlive();
      _started = true;
    } catch (_) {
      // A failed connection must not permanently poison retries.
      _startFuture = null;
      rethrow;
    }
  }

  @override
  Future<void> loadQueue(List<Song> songs, {int startIndex = 0}) =>
      _runtime.loadQueue(songs, startIndex: startIndex);
  @override
  Future<void> synchronizeQueue(List<Song> songs) =>
      _runtime.synchronizeQueue(songs);
  @override
  Future<void> clearQueue() => _runtime.clearQueue();
  @override
  Future<void> play() => _runtime.play();
  @override
  Future<void> pause() => _runtime.pause();
  @override
  Future<void> stop() => _runtime.stop();
  @override
  Future<void> seek(Duration position) => _runtime.seek(position);
  @override
  Future<void> next() => _runtime.next();
  @override
  Future<void> previous() => _runtime.previous();
  @override
  double get playbackSpeed => _playbackSpeed;

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    await _runtime.setPlaybackSpeed(speed);
    _playbackSpeed = speed;
  }

  @override
  Future<void> setPlaybackPitch(double pitch) =>
      _runtime.setPlaybackPitch(pitch);

  @override
  Future<void> setDeckPlaybackParameters({
    required double activeSpeed,
    required double activePitch,
    required double standbySpeed,
    required double standbyPitch,
  }) =>
      _runtime.setDeckPlaybackParameters(
        activeSpeed: activeSpeed,
        activePitch: activePitch,
        standbySpeed: standbySpeed,
        standbyPitch: standbyPitch,
      );

  @override
  Future<void> setDeckPlaybackSpeeds({
    required double activeSpeed,
    required double standbySpeed,
  }) =>
      _runtime.setDeckPlaybackSpeeds(
        activeSpeed: activeSpeed,
        standbySpeed: standbySpeed,
      );

  @override
  Future<void> setAutomaticDjPairGains({
    required double activeGain,
    required double standbyGain,
  }) => _runtime.setAutomaticDjPairGains(
        activeGain: activeGain,
        standbyGain: standbyGain,
      );

  @override
  Future<void> clearAutomaticDjPairGains() =>
      _runtime.clearAutomaticDjPairGains();

  @override
  Future<void> setDeckEqOverlay({
    required String deck,
    required List<double> centersHz,
    required List<double> gainsDb,
  }) =>
      _runtime.setDeckEqOverlay(
        deck: deck,
        centersHz: centersHz,
        gainsDb: gainsDb,
      );

  @override
  Future<void> clearDeckEqOverlay({required String deck}) =>
      _runtime.clearDeckEqOverlay(deck: deck);

  @override
  Future<void> playTransitionPreview({
    required Uri outgoingUri, required Uri incomingUri,
    required Duration outgoingStart, required Duration incomingStart,
    required Duration duration,
    required String strategy,
    required String mode,
    Uri? sfxUri,
    int sfxDurationMs = 0,
    int sfxTriggerOffsetMs = 0,
    double sfxGain = 0.08,
    int sfxFadeInMs = 80,
    int sfxFadeOutMs = 300,
  }) => _runtime.playTransitionPreview(
    outgoingUri: outgoingUri, incomingUri: incomingUri,
    outgoingStart: outgoingStart, incomingStart: incomingStart, duration: duration,
    strategy: strategy, mode: mode, sfxUri: sfxUri,
    sfxDurationMs: sfxDurationMs,
    sfxTriggerOffsetMs: sfxTriggerOffsetMs,
    sfxGain: sfxGain,
    sfxFadeInMs: sfxFadeInMs,
    sfxFadeOutMs: sfxFadeOutMs,
  );

  @override
  Future<void> stopTransitionPreview() => _runtime.stopTransitionPreview();

  @override
  Future<void> pauseTransitionPreview() => _runtime.pauseTransitionPreview();

  @override
  Future<void> resumeTransitionPreview() => _runtime.resumeTransitionPreview();

  @override
  Future<void> seekTransitionPreview(Duration position) =>
      _runtime.seekTransitionPreview(position);

  @override
  Future<void> playAuxiliarySound(
    Uri uri, {
    required double volume,
    Duration startPosition = Duration.zero,
    Duration? endPosition,
  }) => _runtime.playAuxiliarySound(
        uri,
        volume: volume,
        startPosition: startPosition,
        endPosition: endPosition,
      );

  @override
  Future<void> playVoiceCueSound(Uri uri, {double volume = 1.0}) =>
      _runtime.playVoiceCueSound(uri, volume: volume);

  @override
  Future<void> stopVoiceCueSound() => _runtime.stopVoiceCueSound();

  @override
  Future<void> setAuxiliarySoundVolume(double volume) =>
      _runtime.setAuxiliarySoundVolume(volume);

  @override
  Future<void> stopAuxiliarySound() => _runtime.stopAuxiliarySound();

  @override
  Future<void> setAudioFocusHandling(bool enabled) =>
      _runtime.setAudioFocusHandling(enabled);

  @override
  Future<void> setVolume(double value) => _runtime.setVolume(value);
  @override
  Future<void> setRepeatMode(PlaybackQueueRepeatMode mode) =>
      _runtime.setRepeatMode(mode);
  @override
  Future<void> setShuffleMode(bool enabled) =>
      _runtime.setShuffleMode(enabled);
  @override
  Future<void> setGainFactors({
    double? trackLevel,
    double? preamp,
    double? sleepFade,
    double? focusDuck,
  }) =>
      _runtime.setGainFactors(
        trackLevel: trackLevel,
        preamp: preamp,
        sleepFade: sleepFade,
        focusDuck: focusDuck,
      );

  @override
  Future<void> preloadNext(
    Song song, {
    int? queueIndex,
    Duration startPosition = Duration.zero,
  }) =>
      _runtime.preloadNext(
        song,
        queueIndex: queueIndex,
        startPosition: startPosition,
      );
  @override
  Future<void> seekStandby({
    required Duration position,
    required String expectedMediaId,
    required int expectedQueueIndex,
  }) =>
      _runtime.seekStandby(
        position: position,
        expectedMediaId: expectedMediaId,
        expectedQueueIndex: expectedQueueIndex,
      );

  @override
  Future<void> crossfade({required Duration duration}) =>
      _runtime.crossfade(duration: duration);
  @override
  Future<void> cancelCrossfade() => _runtime.cancelCrossfade();

  @override
  Future<void> setCrossfadeCurve(String curve) => _runtime.setCrossfadeCurve(curve);

  @override
  Future<void> enableDjDualDeckMode() => _runtime.enableDjDualDeckMode();

  @override
  Future<void> disableDjDualDeckMode() => _runtime.disableDjDualDeckMode();

  @override
  Future<void> setDjCrossfader(double position) => _runtime.setDjCrossfader(position);

  @override
  Future<void> setDjDeckChannelGain({
    required String deckId,
    required double gain,
  }) => _runtime.setDjDeckChannelGain(deckId: deckId, gain: gain);

  @override
  Future<void> loadDjDeck(String deckId, List<Song> songs, {int startIndex = 0}) =>
      _runtime.loadDjDeck(deckId, songs, startIndex: startIndex);

  @override
  Future<void> playDjDeck(String deckId) => _runtime.playDjDeck(deckId);

  @override
  Future<void> pauseDjDeck(String deckId) => _runtime.pauseDjDeck(deckId);

  @override
  Future<void> clearDjDeck(String deckId) => _runtime.clearDjDeck(deckId);

  @override
  Future<void> setDjDeckPlaybackParameters({
    required String deckId,
    required double speed,
    required double pitch,
  }) => _runtime.setDjDeckPlaybackParameters(
        deckId: deckId,
        speed: speed,
        pitch: pitch,
      );

  @override
  Future<void> seekDjDeck({
    required String deckId,
    required Duration position,
    required String expectedMediaId,
  }) => _runtime.seekDjDeck(
        deckId: deckId,
        position: position,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> setDjDeckEq({
    required String deckId,
    required List<double> gainsDb,
  }) => _runtime.setDjDeckEq(deckId: deckId, gainsDb: gainsDb);

  @override
  Future<void> clearDjDeckEq({required String deckId}) =>
      _runtime.clearDjDeckEq(deckId: deckId);

  @override
  Future<void> setDjDeckFilter({required String deckId, required int type, required double cutoffHz}) =>
      _runtime.setDjDeckFilter(deckId: deckId, type: type, cutoffHz: cutoffHz);

  @override
  Future<void> setDjDeckLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required String expectedMediaId,
  }) => _runtime.setDjDeckLoopRange(
        deckId: deckId,
        start: start,
        end: end,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> setAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
    required int mode,
    required double wet,
    required double feedback,
    required double delayMs,
    required double rateHz,
  }) => _runtime.setAutomaticDjFx(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
        mode: mode,
        wet: wet,
        feedback: feedback,
        delayMs: delayMs,
        rateHz: rateHz,
      );

  @override
  Future<void> clearAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
  }) => _runtime.clearAutomaticDjFx(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> setAutomaticDjLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required Duration triggerAt,
    required int repeatCount,
    required String expectedMediaId,
  }) => _runtime.setAutomaticDjLoopRange(
        deckId: deckId,
        start: start,
        end: end,
        triggerAt: triggerAt,
        repeatCount: repeatCount,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> clearDjDeckLoop({required String deckId}) =>
      _runtime.clearDjDeckLoop(deckId: deckId);

  @override
  Future<bool> isDjScratchControlReady({
    required String deckId,
    required String expectedMediaId,
  }) => _runtime.isDjScratchControlReady(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> setDjScratchControl({
    required String deckId,
    required String expectedMediaId,
    required bool active,
    required double velocity,
    required Duration anchor,
  }) => _runtime.setDjScratchControl(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
        active: active,
        velocity: velocity,
        anchor: anchor,
      );

  @override
  Future<bool> isDjScratchReleaseInFlight({
    required String deckId,
    required String expectedMediaId,
  }) => _runtime.isDjScratchReleaseInFlight(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<Duration?> getDjScratchCursor({
    required String deckId,
    required String expectedMediaId,
  }) => _runtime.getDjScratchCursor(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> beginDjScratchReleaseCapture({
    required String deckId,
    required String expectedMediaId,
  }) => _runtime.beginDjScratchReleaseCapture(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> transferDjScratchReleaseTail({
    required String deckId,
    required String expectedMediaId,
  }) => _runtime.transferDjScratchReleaseTail(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> requestDjScratchRelease({
    required String deckId,
    required String expectedMediaId,
    required Duration cursor,
  }) => _runtime.requestDjScratchRelease(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
        cursor: cursor,
      );

  @override
  Future<void> abortDjScratchReleaseCapture() =>
      _runtime.abortDjScratchReleaseCapture();

  void _ensureAlive() {
    if (_disposed) throw StateError('Media3ProviderSession is disposed.');
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    // A failed observer shutdown must not leave the native Media3 runtime
    // connected in the background. The session owns both resources.
    try {
      await _bridge.dispose();
    } finally {
      await _runtime.dispose();
    }
  }
}
