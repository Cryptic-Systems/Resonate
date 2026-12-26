import 'dart:async';

import '../models/song.dart';
import 'media3_playback_client.dart';
import 'playback_backend.dart';
import 'playback_snapshot.dart';

/// Provider-facing command/state facade for the native Media3 session.
///
/// This class deliberately owns no player objects and no UI state. It converts
/// Resonate's Song/queue model into immutable Media3 descriptors and forwards
/// the native state stream. MusicProvider can migrate its transport boundary
/// through this facade without exposing Media3 implementation details.
class Media3MusicProviderAdapter implements PlaybackBackend, PlaybackTransitionPreviewTelemetryBackend, PlaybackCrossfadeBackend, PlaybackCrossfadeCurveBackend, PlaybackStandbyCueBackend, PlaybackPlaylistSyncBackend, PlaybackSpeedBackend, PlaybackPitchBackend, PlaybackDeckSpeedBackend, PlaybackDeckParametersBackend, PlaybackDeckEqOverlayBackend, PlaybackAutomaticDjGainBackend, PlaybackAudioFocusBackend, PlaybackAuxiliaryEffectsBackend, PlaybackVoiceCueBackend, PlaybackTransitionPreviewBackend, PlaybackDjDeckBackend, PlaybackAutomaticDjLoopBackend, PlaybackDjScratchBackend, PlaybackDjScratchReleaseBackend, PlaybackDjScratchReadinessBackend {
  Media3MusicProviderAdapter({Media3PlaybackClient? client})
      : _client = client ?? Media3PlaybackClient();

  final Media3PlaybackClient _client;

  // Native gain updates replace the complete factor set atomically. Retain the
  // last applied values so partial updates cannot reset other active factors.
  double _trackLevel = 1.0;
  double _preamp = 1.0;
  double _sleepFade = 1.0;
  double _focusDuck = 1.0;
  Future<void> _gainUpdateTail = Future<void>.value();

  @override
  Stream<PlaybackSnapshot> get states => _client.states.map(_snapshotFromMedia3);

  @override
  Stream<Map<String, Object?>> get transitionPreviewStates =>
      _client.states.map((state) => state.transitionPreview);

  @override
  Future<void> loadQueue(List<Song> songs, {int startIndex = 0}) async {
    final resolvedStartIndex = resolvePlayableStartIndex(songs, startIndex);
    final playable = songs
        .where((song) => song.filePath.trim().isNotEmpty)
        .toList(growable: false);
    await _client.setQueue(
      playable.map(Media3QueueItem.fromSong).toList(growable: false),
      startIndex: resolvedStartIndex,
    );
  }

  @override
  Future<void> synchronizeQueue(List<Song> songs) async {
    final playable = songs
        .where((song) => song.filePath.trim().isNotEmpty)
        .toList(growable: false);
    if (playable.isEmpty) {
      await _client.clearQueue();
      return;
    }
    await _client.synchronizeQueue(
      playable.map(Media3QueueItem.fromSong).toList(growable: false),
    );
  }

  /// Maps an original Resonate queue index into the filtered native queue.
  /// A selected unplayable song is rejected instead of silently starting a
  /// different track.
  static int resolvePlayableStartIndex(List<Song> songs, int startIndex) {
    if (startIndex < 0 || startIndex >= songs.length) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Must identify an item in the original queue.');
    }
    if (songs[startIndex].filePath.trim().isEmpty) {
      throw ArgumentError.value(startIndex, 'startIndex', 'The selected queue item is not playable.');
    }
    if (!songs.any((song) => song.filePath.trim().isNotEmpty)) {
      throw ArgumentError.value(songs, 'songs', 'Queue contains no playable tracks.');
    }
    return songs
        .take(startIndex)
        .where((song) => song.filePath.trim().isNotEmpty)
        .length;
  }

  /// Maps a native playable-queue index back to Resonate's original queue.
  /// Returns null for an invalid native index; callers must not guess a track.
  static int? resolveOriginalQueueIndex(List<Song> songs, int playableIndex) {
    if (playableIndex < 0) return null;
    var nativeIndex = 0;
    for (var originalIndex = 0; originalIndex < songs.length; originalIndex++) {
      if (songs[originalIndex].filePath.trim().isEmpty) continue;
      if (nativeIndex == playableIndex) return originalIndex;
      nativeIndex++;
    }
    return null;
  }

  /// Resolves the original queue occurrence represented by a native snapshot.
  ///
  /// Media IDs are authoritative when present. The native index disambiguates
  /// repeated occurrences of the same song; a unique ID can recover from a
  /// stale index. If an ID is present but cannot be reconciled, return null
  /// rather than silently binding state to a different song.
  static int? resolveCurrentQueueIndex(
    List<Song> originalQueue, {
    required String? mediaId,
    required int playableIndex,
  }) {
    final indexedOriginal = resolveOriginalQueueIndex(originalQueue, playableIndex);
    final hasMediaId = mediaId != null && mediaId.isNotEmpty;

    if (!hasMediaId) return indexedOriginal;

    if (indexedOriginal != null && originalQueue[indexedOriginal].id == mediaId) {
      return indexedOriginal;
    }

    int? uniqueMatch;
    for (var i = 0; i < originalQueue.length; i++) {
      final song = originalQueue[i];
      if (song.filePath.trim().isEmpty || song.id != mediaId) continue;
      if (uniqueMatch != null) return null;
      uniqueMatch = i;
    }
    return uniqueMatch;
  }

  /// Resolves native state by stable media ID and queue occurrence.
  static Song? resolveCurrentSong(
    List<Song> originalQueue, {
    required String? mediaId,
    required int playableIndex,
  }) {
    final originalIndex = resolveCurrentQueueIndex(
      originalQueue,
      mediaId: mediaId,
      playableIndex: playableIndex,
    );
    if (originalIndex == null) return null;
    return originalQueue[originalIndex];
  }

  @override
  Future<void> clearQueue() => _client.clearQueue();

  @override
  Future<void> play() => _client.play();

  @override
  Future<void> pause() => _client.pause();

  @override
  Future<void> stop() => _client.stop();

  @override
  Future<void> seek(Duration position) => _client.seekTo(position);

  @override
  Future<void> next() => _client.skipToNext();

  @override
  Future<void> previous() => _client.skipToPrevious();

  @override
  Future<void> setPlaybackSpeed(double speed) => _client.setPlaybackSpeed(speed);

  @override
  Future<void> setPlaybackPitch(double pitch) => _client.setPlaybackPitch(pitch);

  @override
  Future<void> setDeckPlaybackParameters({
    required double activeSpeed,
    required double activePitch,
    required double standbySpeed,
    required double standbyPitch,
  }) =>
      _client.setDeckPlaybackParameters(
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
      _client.setDeckPlaybackSpeeds(
        activeSpeed: activeSpeed,
        standbySpeed: standbySpeed,
      );

  @override
  Future<void> setAutomaticDjPairGains({
    required double activeGain,
    required double standbyGain,
  }) => _client.setAutomaticDjPairGains(
        activeGain: activeGain,
        standbyGain: standbyGain,
      );

  @override
  Future<void> clearAutomaticDjPairGains() => _client.clearAutomaticDjPairGains();

  @override
  Future<void> setDeckEqOverlay({
    required String deck,
    required List<double> centersHz,
    required List<double> gainsDb,
  }) => _client.setDeckEqOverlay(
        deck: deck,
        centersHz: centersHz,
        gainsDb: gainsDb,
      );

  @override
  Future<void> clearDeckEqOverlay({required String deck}) =>
      _client.clearDeckEqOverlay(deck: deck);

  @override
  Future<void> playTransitionPreview({
    required Uri outgoingUri, required Uri incomingUri,
    required Duration outgoingStart, required Duration incomingStart,
    required Duration duration, required String strategy, required String mode,
    Uri? sfxUri,
    int sfxDurationMs = 0,
    int sfxTriggerOffsetMs = 0,
    double sfxGain = 0.08,
    int sfxFadeInMs = 80,
    int sfxFadeOutMs = 300,
  }) => _client.previewTransition(
    outgoingUri: outgoingUri, incomingUri: incomingUri,
    outgoingStart: outgoingStart, incomingStart: incomingStart, duration: duration,
    strategy: strategy, mode: mode, sfxUri: sfxUri,
    sfxDuration: Duration(milliseconds: sfxDurationMs),
    sfxTriggerOffset: Duration(milliseconds: sfxTriggerOffsetMs),
    sfxGain: sfxGain,
    sfxFadeIn: Duration(milliseconds: sfxFadeInMs),
    sfxFadeOut: Duration(milliseconds: sfxFadeOutMs),
  );

  @override
  Future<void> stopTransitionPreview() => _client.stopTransitionPreview();

  @override
  Future<void> pauseTransitionPreview() => _client.pauseTransitionPreview();

  @override
  Future<void> resumeTransitionPreview() => _client.resumeTransitionPreview();

  @override
  Future<void> seekTransitionPreview(Duration position) =>
      _client.seekTransitionPreview(position);

  @override
  Future<void> playAuxiliarySound(
    Uri uri, {
    required double volume,
    Duration startPosition = Duration.zero,
    Duration? endPosition,
  }) => _client.playAuxiliarySound(
        uri,
        volume: volume,
        startPosition: startPosition,
        endPosition: endPosition,
      );

  @override
  Future<void> playVoiceCueSound(Uri uri, {double volume = 1.0}) =>
      _client.playVoiceCueSound(uri, volume: volume);

  @override
  Future<void> stopVoiceCueSound() => _client.stopVoiceCueSound();

  @override
  Future<void> setAuxiliarySoundVolume(double volume) =>
      _client.setAuxiliarySoundVolume(volume);

  @override
  Future<void> stopAuxiliarySound() => _client.stopAuxiliarySound();

  @override
  Future<void> setAudioFocusHandling(bool enabled) =>
      _client.setAudioFocusHandling(enabled);

  @override
  Future<void> setVolume(double value) => _client.setVolume(value);

  @override
  Future<void> setRepeatMode(PlaybackQueueRepeatMode mode) =>
      _client.setRepeatMode(mode.nativeValue);

  @override
  Future<void> setShuffleMode(bool enabled) => _client.setShuffleMode(enabled);

  @override
  Future<void> setGainFactors({
    double? trackLevel,
    double? preamp,
    double? sleepFade,
    double? focusDuck,
  }) {
    // Partial updates depend on the last accepted factor set. Serialize them
    // here as well as in Media3PlaybackRuntime so direct backend callers cannot
    // compute concurrent candidates from the same stale cache.
    final result = _gainUpdateTail.then((_) async {
      final nextTrackLevel = trackLevel ?? _trackLevel;
      final nextPreamp = preamp ?? _preamp;
      final nextSleepFade = sleepFade ?? _sleepFade;
      final nextFocusDuck = focusDuck ?? _focusDuck;

      await _client.setGainFactors(
        trackLevel: nextTrackLevel,
        preamp: nextPreamp,
        sleepFade: nextSleepFade,
        focusDuck: nextFocusDuck,
      );

      // Commit only after native acceptance. Rejection leaves the previous
      // accepted values available to the next queued partial update.
      _trackLevel = nextTrackLevel;
      _preamp = nextPreamp;
      _sleepFade = nextSleepFade;
      _focusDuck = nextFocusDuck;
    });
    // A rejected update must not poison the lane for later valid updates.
    _gainUpdateTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  @override
  Future<void> preloadNext(
    Song song, {
    List<Song>? queue,
    int? startIndex,
    Duration startPosition = Duration.zero,
  }) async {
    if (startPosition.isNegative) {
      throw ArgumentError.value(
        startPosition,
        'startPosition',
        'Must not be negative.',
      );
    }
    final item = Media3QueueItem.fromSong(song);
    final songs = queue;
    if (songs == null || songs.isEmpty) {
      await _client.preloadNext(item, startPosition: startPosition);
      return;
    }
    if (startIndex == null || startIndex < 0 || startIndex >= songs.length) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Must identify the incoming queue occurrence.');
    }
    final selectedSong = songs[startIndex];
    if (selectedSong.id != song.id || selectedSong.filePath.trim() != song.filePath.trim()) {
      throw ArgumentError('The incoming song must match the selected queue occurrence.');
    }
    // Use the same validation/index mapping as initial queue loads. Otherwise
    // an unplayable selected occurrence is filtered out and its native index
    // silently points at a different song during crossfade preload.
    final nativeStartIndex = resolvePlayableStartIndex(songs, startIndex);
    final playable = songs.where((entry) => entry.filePath.trim().isNotEmpty).toList(growable: false);
    await _client.preloadNext(
      item,
      queue: playable.map(Media3QueueItem.fromSong).toList(growable: false),
      startIndex: nativeStartIndex,
      startPosition: startPosition,
    );
  }

  @override
  Future<void> seekStandby({
    required Duration position,
    required String expectedMediaId,
    required int expectedQueueIndex,
  }) => _client.seekStandby(
        position: position,
        expectedMediaId: expectedMediaId,
        expectedQueueIndex: expectedQueueIndex,
      );

  @override
  Future<void> crossfade({required Duration duration}) =>
      _client.crossfade(duration: duration);

  @override
  Future<void> cancelCrossfade() => _client.cancelCrossfade();

  @override
  Future<void> setCrossfadeCurve(String curve) => _client.setCrossfadeCurve(curve);

  @override
  Future<void> enableDjDualDeckMode() => _client.enableDjDualDeckMode();

  @override
  Future<void> disableDjDualDeckMode() => _client.disableDjDualDeckMode();

  @override
  Future<void> setDjCrossfader(double position) => _client.setDjCrossfader(position);

  @override
  Future<void> setDjDeckChannelGain({
    required String deckId,
    required double gain,
  }) => _client.setDjDeckChannelGain(deckId: deckId, gain: gain);

  @override
  Future<void> loadDjDeck(String deckId, List<Song> songs, {int startIndex = 0}) async {
    final playable = songs.where((song) => song.filePath.trim().isNotEmpty)
        .toList(growable: false);
    final playableStart = resolvePlayableStartIndex(songs, startIndex);
    await _client.loadDjDeck(
      deckId,
      playable.map(Media3QueueItem.fromSong).toList(growable: false),
      startIndex: playableStart,
    );
  }

  @override
  Future<void> playDjDeck(String deckId) => _client.playDjDeck(deckId);

  @override
  Future<void> pauseDjDeck(String deckId) => _client.pauseDjDeck(deckId);

  @override
  Future<void> clearDjDeck(String deckId) => _client.clearDjDeck(deckId);

  @override
  Future<void> setDjDeckPlaybackParameters({
    required String deckId,
    required double speed,
    required double pitch,
  }) => _client.setDjDeckPlaybackParameters(
        deckId: deckId,
        speed: speed,
        pitch: pitch,
      );

  @override
  Future<void> seekDjDeck({
    required String deckId,
    required Duration position,
    required String expectedMediaId,
  }) => _client.seekDjDeck(
        deckId: deckId,
        position: position,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> setDjDeckEq({
    required String deckId,
    required List<double> gainsDb,
  }) => _client.setDjDeckEq(deckId: deckId, gainsDb: gainsDb);

  @override
  Future<void> clearDjDeckEq({required String deckId}) =>
      _client.clearDjDeckEq(deckId: deckId);

  @override
  Future<void> setDjDeckFilter({required String deckId, required int type, required double cutoffHz}) =>
      _client.setDjDeckFilter(deckId: deckId, type: type, cutoffHz: cutoffHz);

  @override
  Future<void> setDjDeckLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required String expectedMediaId,
  }) => _client.setDjDeckLoopRange(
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
  }) => _client.setAutomaticDjFx(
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
  }) => _client.clearAutomaticDjFx(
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
  }) => _client.setAutomaticDjLoopRange(
        deckId: deckId,
        start: start,
        end: end,
        triggerAt: triggerAt,
        repeatCount: repeatCount,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> clearDjDeckLoop({required String deckId}) =>
      _client.clearDjDeckLoop(deckId: deckId);

  @override
  Future<bool> isDjScratchReleaseInFlight({
    required String deckId,
    required String expectedMediaId,
  }) => _client.isDjScratchReleaseInFlight(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<Duration?> getDjScratchCursor({
    required String deckId,
    required String expectedMediaId,
  }) => _client.getDjScratchCursor(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> beginDjScratchReleaseCapture({
    required String deckId,
    required String expectedMediaId,
  }) => _client.beginDjScratchReleaseCapture(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> transferDjScratchReleaseTail({
    required String deckId,
    required String expectedMediaId,
  }) => _client.transferDjScratchReleaseTail(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
      );

  @override
  Future<void> requestDjScratchRelease({
    required String deckId,
    required String expectedMediaId,
    required Duration cursor,
  }) => _client.requestDjScratchRelease(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
        cursor: cursor,
      );

  @override
  Future<void> abortDjScratchReleaseCapture() =>
      _client.abortDjScratchReleaseCapture();

  @override
  Future<bool> isDjScratchControlReady({
    required String deckId,
    required String expectedMediaId,
  }) => _client.isDjScratchControlReady(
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
  }) => _client.setDjScratchControl(
        deckId: deckId,
        expectedMediaId: expectedMediaId,
        active: active,
        velocity: velocity,
        anchor: anchor,
      );

  @override
  Future<PlaybackSnapshot> currentState() async =>
      _snapshotFromMedia3(await _client.getState());

  static PlaybackSnapshot _snapshotFromMedia3(Media3PlaybackState state) =>
      PlaybackSnapshot(
        connected: state.connected,
        isPlaying: state.isPlaying,
        isReady: state.playbackState == 3,
        playWhenReady: state.playWhenReady,
        position: state.position,
        bufferedPosition: state.bufferedPosition,
        isBuffering: state.isBuffering,
        isCompleted: state.isCompleted,
        auxiliarySoundPlaying: state.auxiliarySoundPlaying,
        voiceCuePlaying: state.voiceCuePlaying,
        duration: state.duration,
        mediaId: state.mediaId,
        title: state.title,
        artist: state.artist,
        album: state.album,
        currentQueueIndex: state.currentMediaItemIndex,
        queueLength: state.mediaItemCount,
        volume: state.volume,
        audioSessionId: state.audioSessionId,
        standbyAudioSessionId: state.standbyAudioSessionId,
        activeDeckId: state.activeDeckId,
        crossfadeStatus: state.crossfadeStatus,
        crossfadeProgress: state.crossfadeProgress,
        activeDeckVolume: state.activeDeckVolume,
        standbyDeckVolume: state.standbyDeckVolume,
        activeDeckSpeed: state.activeDeckSpeed,
        activeDeckPitch: state.activeDeckPitch,
        standbyDeckSpeed: state.standbyDeckSpeed,
        standbyDeckPitch: state.standbyDeckPitch,
        incomingMediaId: state.incomingMediaId,
        incomingReady: state.incomingReady,
        incomingPosition: state.incomingPosition,
        djDualDeckMode: state.djDualDeckMode,
        djCrossfaderPosition: state.djCrossfaderPosition,
        deckA: _deckSnapshot(state.deckA),
        deckB: _deckSnapshot(state.deckB),
        audioUnderrunCountA: state.audioUnderrunCountA,
        audioUnderrunCountB: state.audioUnderrunCountB,
        scratchDiagnosticsA: state.scratchDiagnosticsA,
        scratchDiagnosticsB: state.scratchDiagnosticsB,
        lastUnderrunDeck: state.lastUnderrunDeck,
        lastUnderrunBufferSizeFrames: state.lastUnderrunBufferSizeFrames,
        lastUnderrunBufferSizeMs: state.lastUnderrunBufferSizeMs,
        lastUnderrunElapsedSinceFeedMs: state.lastUnderrunElapsedSinceFeedMs,
        lastUnderrunElapsedRealtimeMs: state.lastUnderrunElapsedRealtimeMs,
        repeatMode: state.repeatMode,
        shuffleModeEnabled: state.shuffleModeEnabled,
        hasError: state.hasError,
        error: state.error,
      );

  static PlaybackDeckSnapshot? _deckSnapshot(Media3DjDeckSnapshot? deck) {
    if (deck == null) return null;
    return PlaybackDeckSnapshot(
      deckId: deck.deckId,
      mediaId: deck.mediaId,
      title: deck.title,
      artist: deck.artist,
      album: deck.album,
      position: deck.position,
      bufferedPosition: deck.bufferedPosition,
      duration: deck.duration,
      isPlaying: deck.isPlaying,
      playWhenReady: deck.playWhenReady,
      playbackState: deck.playbackState,
      mediaItemIndex: deck.mediaItemIndex,
      mediaItemCount: deck.mediaItemCount,
      volume: deck.volume,
      channelGain: deck.channelGain,
      speed: deck.speed,
      pitch: deck.pitch,
      audioSessionId: deck.audioSessionId,
      loopActive: deck.loopActive,
      loopStart: deck.loopStart,
      loopEnd: deck.loopEnd,
    );
  }

  static Uri sourceUriForPath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(path, 'path', 'Media path must not be empty.');
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.hasScheme) return parsed;
    return Uri.file(trimmed);
  }

  static Uri? artworkUriForPath(String? path) {
    final trimmed = path?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.hasScheme) return parsed;
    return Uri.file(trimmed);
  }
}