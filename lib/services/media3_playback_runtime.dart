import 'dart:async';

import '../models/song.dart';
import 'dj_transition_preview_contract.dart';
import 'media3_music_provider_adapter.dart';
import 'playback_backend.dart';
import 'playback_snapshot.dart';

/// Provider-facing Media3 runtime: one backend, one queue, one reconciled state.
///
/// MusicProvider delegates playback to this runtime through the injected
/// Media3 session. It owns queue reconciliation and the single authoritative
/// playback snapshot; native Media3 owns physical players and transitions.
class Media3PlaybackRuntime {
  Media3PlaybackRuntime(this._backend);

  final PlaybackBackend _backend;
  final StreamController<Media3RuntimeState> _states =
      StreamController<Media3RuntimeState>.broadcast();

  StreamSubscription<PlaybackSnapshot>? _subscription;
  List<Song> _queue = const <Song>[];
  Media3RuntimeState _current = const Media3RuntimeState.empty();
  bool _disposed = false;
  int _snapshotRevision = 0;
  bool _queueLoadInProgress = false;
  PlaybackSnapshot? _pendingQueueSnapshot;
  Future<void> _connectTail = Future<void>.value();
  Future<void> _commandTail = Future<void>.value();
  Future<void> _previewCommandTail = Future<void>.value();

  Stream<Media3RuntimeState> get states => _states.stream;

  Stream<Map<String, Object?>> get transitionPreviewStates {
    final backend = _backend;
    if (backend is PlaybackTransitionPreviewTelemetryBackend) {
      return (backend as PlaybackTransitionPreviewTelemetryBackend).transitionPreviewStates;
    }
    return Stream<Map<String, Object?>>.value(const <String, Object?>{});
  }
  Media3RuntimeState get current => _current;
  List<Song> get queue => List<Song>.unmodifiable(_queue);

  /// Starts listening before reading the initial state so a fast native state
  /// update cannot be missed between the snapshot request and subscription.
  Future<void> connect() {
    _ensureAlive();
    // Session startup can be requested by multiple owners at once. Serialize
    // reconnects so two callers cannot both pass the cancellation await and
    // leave duplicate native-state subscriptions behind.
    final result = _connectTail.then((_) {
      _ensureAlive();
      return _connectOnce();
    });
    _connectTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  Future<void> refreshState() async {
    _ensureAlive();
    final revisionBeforeRead = _snapshotRevision;
    final snapshot = await _backend.currentState();
    if (_disposed) return;
    if (_snapshotRevision == revisionBeforeRead) _acceptSnapshot(snapshot);
  }

  Future<void> _connectOnce() async {
    await _subscription?.cancel();
    _ensureAlive();
    _subscription = _backend.states.listen((snapshot) {
      if (_disposed) return;
      _snapshotRevision++;
      if (_queueLoadInProgress) {
        // Do not publish a native event against the old queue while a new
        // queue is being installed. The latest event is reconciled once the
        // backend has either accepted or rejected the replacement.
        _pendingQueueSnapshot = snapshot;
        return;
      }
      _acceptSnapshot(snapshot);
    });
    final revisionBeforeRead = _snapshotRevision;
    try {
      final initial = await _backend.currentState();
      // Disposal may happen while the native snapshot request is in flight.
      // Never publish late state after the runtime has closed its stream.
      if (_disposed) return;
      // A stream event received while the snapshot request was in flight is
      // newer than that request's result. Never let the delayed read roll state
      // backwards after reconnecting to the native service.
      if (_snapshotRevision == revisionBeforeRead) {
        _acceptSnapshot(initial);
      }
    } catch (_) {
      // A not-yet-connected native service will publish its first valid state
      // through the stream. Keep the runtime alive for that connection.
    }
  }

  Future<void> loadQueue(List<Song> songs, {int startIndex = 0}) async {
    _ensureAlive();
    if (songs.isEmpty) throw ArgumentError.value(songs, 'songs', 'Queue must not be empty.');
    if (startIndex < 0 || startIndex >= songs.length) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Must identify an item in the queue.');
    }
    if (songs[startIndex].filePath.trim().isEmpty) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Selected track is not playable.');
    }

    // Match live queue synchronization: discard unplayable neighbours before
    // sending the playlist to Media3, while preserving the selected track.
    final playable = songs
        .where((song) => song.filePath.trim().isNotEmpty)
        .toList(growable: false);
    if (playable.isEmpty) {
      throw ArgumentError.value(songs, 'songs', 'Queue contains no playable tracks.');
    }
    // Count playable entries before the requested occurrence. Identity lookup
    // alone is ambiguous when the same Song instance appears more than once.
    final playableStartIndex = songs
        .take(startIndex)
        .where((song) => song.filePath.trim().isNotEmpty)
        .length;
    if (playableStartIndex < 0) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Selected track is not playable.');
    }

    final nextQueue = List<Song>.unmodifiable(playable);
    await _run(() => _loadQueueWithinLane(
          nextQueue,
          startIndex: playableStartIndex,
        ));
  }

  /// Installs a queue while the caller owns the serialized command lane.
  /// Keeping this separate lets queue synchronization treat replacement,
  /// position restoration, and play intent as one indivisible operation.
  Future<void> _loadQueueWithinLane(
    List<Song> nextQueue, {
    required int startIndex,
  }) async {
      // Buffer native snapshots while queue identity is changing. Publishing
      // them immediately would reconcile a new native index against the old
      // Dart queue and briefly expose the wrong current song.
      _queueLoadInProgress = true;
      _pendingQueueSnapshot = null;
      try {
        await _backend.loadQueue(nextQueue, startIndex: startIndex);
        // Disposal can race a slow native queue load. Do not commit queue
        // identity or publish post-disposal state when that load eventually
        // completes.
        _ensureAlive();
      } catch (_) {
        _queueLoadInProgress = false;
        final pending = _pendingQueueSnapshot;
        _pendingQueueSnapshot = null;
        if (pending != null) {
          // A failed replacement never commits its queue identity. Reconcile a
          // buffered native event only if it can still identify an item in the
          // previously committed queue; otherwise it may describe a partial
          // native replacement and must not erase the last known-good state.
          final pendingIndex =
              Media3MusicProviderAdapter.resolveCurrentQueueIndex(
            _queue,
            mediaId: pending.mediaId,
            playableIndex: pending.currentQueueIndex,
          );
          if (pendingIndex != null) _acceptSnapshot(pending);
        }
        rethrow;
      }

      // Commit queue identity only after the backend accepted the queue.
      _queue = nextQueue;
      _queueLoadInProgress = false;
      final pending = _pendingQueueSnapshot;
      _pendingQueueSnapshot = null;
      if (pending != null) {
        final pendingIndex =
            Media3MusicProviderAdapter.resolveCurrentQueueIndex(
          _queue,
          mediaId: pending.mediaId,
          playableIndex: pending.currentQueueIndex,
        );
        // Drop an outgoing-queue snapshot rather than briefly clearing or
        // misidentifying the newly selected track. A fresh state read below
        // or the next native event will publish the accepted queue's state.
        if (pendingIndex != null) _acceptSnapshot(pending);
      }

      final revisionBeforeRead = _snapshotRevision;
      try {
        final loadedState = await _backend.currentState();
        if (_snapshotRevision == revisionBeforeRead) {
          _acceptSnapshot(loadedState);
        }
      } catch (_) {
        // The native event stream remains authoritative if a snapshot read is
        // temporarily unavailable after a successful queue load.
      }
  }

  /// Reconciles a live queue edit without changing the selected track when it
  /// still exists. The native queue is replaced at the current position and
  /// playback intent is restored after the new queue is accepted. This also
  /// invalidates any prepared crossfade deck so it cannot promote a stale item.
  Future<void> synchronizeQueue(List<Song> songs) async {
    _ensureAlive();
    if (songs.isEmpty) {
      await clearQueue();
      return;
    }

    final playable = songs
        .where((song) => song.filePath.trim().isNotEmpty)
        .toList(growable: false);
    if (playable.isEmpty) {
      throw ArgumentError.value(
        songs,
        'songs',
        'Queue contains no playable tracks.',
      );
    }

    // Resolve the previous state only after earlier transport commands finish.
    // The queue replacement, optional seek, and play/pause restoration then
    // remain in the same command lane, so a concurrent seek or pause cannot
    // be overwritten by a stale snapshot captured before synchronization.
    await _run(() async {
      // Queue observers can report the same list repeatedly. A full native
      // replacement here would cancel a valid preload, reload the current
      // item, and briefly rebuffer playback despite there being no edit.
      if (_sameQueue(_queue, playable)) return;

      final previousSong = _current.currentSong;
      final previousIndex = _current.currentQueueIndex ?? 0;
      final previousPosition = _current.position;
      final wasPlaying = _current.isPlaying;
      var nextIndex = -1;

      if (previousSong != null) {
        if (previousIndex >= 0 &&
            previousIndex < playable.length &&
            _sameTrack(playable[previousIndex], previousSong)) {
          nextIndex = previousIndex;
        } else {
          for (var i = 0; i < playable.length; i++) {
            if (_sameTrack(playable[i], previousSong)) {
              nextIndex = i;
              break;
            }
          }
        }
      }
      if (nextIndex < 0) {
        nextIndex = previousIndex.clamp(0, playable.length - 1).toInt();
      }
      // A removed current track must not transfer its old timestamp to the
      // fallback track. Only preserve position when the same track remains.
      final preservePosition = previousSong != null &&
          _sameTrack(playable[nextIndex], previousSong);

      if (_backend is PlaybackPlaylistSyncBackend) {
        await _synchronizeQueueInPlace(playable);
        return;
      }

      if (_backend is PlaybackCrossfadeBackend) {
        await (_backend as PlaybackCrossfadeBackend).cancelCrossfade();
      }
      await _loadQueueWithinLane(playable, startIndex: nextIndex);
      if (preservePosition) {
        await _backend.seek(previousPosition);
      }
      if (wasPlaying) {
        await _backend.play();
      } else {
        await _backend.pause();
      }
    });
  }

  /// Reconciles the native playlist without replacing the active player. The
  /// backend owns the in-place edit and invalidates any stale standby preload.
  Future<void> _synchronizeQueueInPlace(List<Song> nextQueue) async {
    final backend = _backend as PlaybackPlaylistSyncBackend;
    _queueLoadInProgress = true;
    _pendingQueueSnapshot = null;
    try {
      await backend.synchronizeQueue(nextQueue);
      _ensureAlive();
    } catch (_) {
      _queueLoadInProgress = false;
      final pending = _pendingQueueSnapshot;
      _pendingQueueSnapshot = null;
      if (pending != null) {
        final pendingIndex = Media3MusicProviderAdapter.resolveCurrentQueueIndex(
          _queue,
          mediaId: pending.mediaId,
          playableIndex: pending.currentQueueIndex,
        );
        if (pendingIndex != null) _acceptSnapshot(pending);
      }
      rethrow;
    }

    _queue = List<Song>.unmodifiable(nextQueue);
    _queueLoadInProgress = false;
    final pending = _pendingQueueSnapshot;
    _pendingQueueSnapshot = null;
    if (pending != null) {
      final pendingIndex = Media3MusicProviderAdapter.resolveCurrentQueueIndex(
        _queue,
        mediaId: pending.mediaId,
        playableIndex: pending.currentQueueIndex,
      );
      if (pendingIndex != null) _acceptSnapshot(pending);
    }
    final revisionBeforeRead = _snapshotRevision;
    try {
      final state = await _backend.currentState();
      if (_snapshotRevision == revisionBeforeRead) _acceptSnapshot(state);
    } catch (_) {
      // The native state stream remains authoritative if a snapshot read fails.
    }
  }

  bool _sameQueue(List<Song> left, List<Song> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      final a = left[i];
      final b = right[i];
      if (a.id != b.id ||
          a.filePath.trim() != b.filePath.trim() ||
          a.title != b.title ||
          a.artist != b.artist ||
          a.album != b.album ||
          a.duration != b.duration ||
          a.dateAdded != b.dateAdded ||
          a.albumArt != b.albumArt) {
        return false;
      }
    }
    return true;
  }

  bool _sameTrack(Song left, Song right) =>
      left.id == right.id && left.filePath.trim() == right.filePath.trim();

  /// Clears queue identity only after the native backend accepts the clear.
  /// A failed command preserves the last committed Dart queue and state.
  Future<void> clearQueue() async {
    _ensureAlive();
    await _run(() async {
      _queueLoadInProgress = true;
      _pendingQueueSnapshot = null;
      try {
        await _backend.clearQueue();
        _ensureAlive();
      } catch (_) {
        _queueLoadInProgress = false;
        final pending = _pendingQueueSnapshot;
        _pendingQueueSnapshot = null;
        if (pending != null) {
          // A rejected clear must retain the previously committed queue. Ignore
          // snapshots that can only describe a partially-cleared native queue.
          final pendingIndex =
              Media3MusicProviderAdapter.resolveCurrentQueueIndex(
            _queue,
            mediaId: pending.mediaId,
            playableIndex: pending.currentQueueIndex,
          );
          if (pendingIndex != null) _acceptSnapshot(pending);
        }
        rethrow;
      }
      _queue = const <Song>[];
      _queueLoadInProgress = false;
      _pendingQueueSnapshot = null;
      final revisionBeforeRead = _snapshotRevision;
      try {
        final clearedState = await _backend.currentState();
        // A native state event delivered while the follow-up read was in
        // flight is newer than that read. Do not let a delayed snapshot roll
        // the reconciled state backwards after the queue has been cleared.
        if (_snapshotRevision == revisionBeforeRead) {
          _acceptSnapshot(clearedState);
        }
      } catch (_) {
        // Native clear was accepted, so never leave a stale current song
        // visible just because the follow-up snapshot was temporarily lost.
        // But don't erase a newer state event that arrived during the read.
        if (_snapshotRevision == revisionBeforeRead) {
          _current = const Media3RuntimeState.empty();
          if (!_states.isClosed) _states.add(_current);
        }
      }
    });
  }

  Future<void> play() => _run(_backend.play);
  Future<void> pause() => _run(_backend.pause);
  Future<void> stop() => _run(_backend.stop);
  Future<void> seek(Duration position) => _run(() => _backend.seek(position));
  Future<void> next() => _run(_backend.next);
  Future<void> previous() => _run(_backend.previous);
  Future<void> setPlaybackSpeed(double speed) {
    _ensureAlive();
    if (!speed.isFinite || speed < 0.5 || speed > 2.0) {
      throw ArgumentError.value(speed, 'speed', 'Must be finite and between 0.5 and 2.0.');
    }
    final backend = _backend;
    if (backend is! PlaybackSpeedBackend) {
      throw UnsupportedError('The active playback backend does not support speed changes.');
    }
    final speedBackend = backend as PlaybackSpeedBackend;
    return _run(() => speedBackend.setPlaybackSpeed(speed));
  }

  Future<void> setPlaybackPitch(double pitch) {
    _ensureAlive();
    if (!pitch.isFinite || pitch < 0.5 || pitch > 2.0) {
      throw ArgumentError.value(pitch, 'pitch', 'Must be finite and between 0.5 and 2.0.');
    }
    final backend = _backend;
    if (backend is! PlaybackPitchBackend) {
      throw UnsupportedError('The active playback backend does not support pitch changes.');
    }
    final pitchBackend = backend as PlaybackPitchBackend;
    return _run(() => pitchBackend.setPlaybackPitch(pitch));
  }

  Future<void> setDeckPlaybackParameters({
    required double activeSpeed,
    required double activePitch,
    required double standbySpeed,
    required double standbyPitch,
  }) {
    _ensureAlive();
    final values = <String, double>{
      'activeSpeed': activeSpeed,
      'activePitch': activePitch,
      'standbySpeed': standbySpeed,
      'standbyPitch': standbyPitch,
    };
    for (final entry in values.entries) {
      if (!entry.value.isFinite || entry.value < 0.5 || entry.value > 2.0) {
        throw ArgumentError.value(
          entry.value, entry.key, 'Must be finite and between 0.5 and 2.0.',
        );
      }
    }
    final backend = _backend;
    if (backend is! PlaybackDeckParametersBackend) {
      throw UnsupportedError(
        'The active playback backend does not support independent deck parameters.',
      );
    }
    final parametersBackend = backend as PlaybackDeckParametersBackend;
    return _run(() => parametersBackend.setDeckPlaybackParameters(
      activeSpeed: activeSpeed,
      activePitch: activePitch,
      standbySpeed: standbySpeed,
      standbyPitch: standbyPitch,
    ));
  }

  Future<void> setDeckPlaybackSpeeds({
    required double activeSpeed,
    required double standbySpeed,
  }) {
    _ensureAlive();
    for (final entry in <String, double>{
      'activeSpeed': activeSpeed,
      'standbySpeed': standbySpeed,
    }.entries) {
      if (!entry.value.isFinite || entry.value < 0.5 || entry.value > 2.0) {
        throw ArgumentError.value(
          entry.value,
          entry.key,
          'Must be finite and between 0.5 and 2.0.',
        );
      }
    }
    final backend = _backend;
    if (backend is! PlaybackDeckSpeedBackend) {
      throw UnsupportedError(
        'The active playback backend does not support independent deck speeds.',
      );
    }
    final deckSpeedBackend = backend as PlaybackDeckSpeedBackend;
    return _run(() => deckSpeedBackend.setDeckPlaybackSpeeds(
          activeSpeed: activeSpeed,
          standbySpeed: standbySpeed,
        ));
  }

  Future<void> setDeckEqOverlay({
    required String deck,
    required List<double> centersHz,
    required List<double> gainsDb,
  }) {
    _ensureAlive();
    if (deck != 'active' && deck != 'standby') {
      throw ArgumentError.value(deck, 'deck', 'Must be active or standby.');
    }
    if (centersHz.isEmpty || centersHz.length != gainsDb.length ||
        centersHz.length > 31) {
      throw ArgumentError('EQ overlay requires 1–31 matching frequency/gain bands.');
    }
    for (var i = 0; i < centersHz.length; i++) {
      if (!centersHz[i].isFinite || centersHz[i] < 20.0 || centersHz[i] > 20000.0 ||
          !gainsDb[i].isFinite || gainsDb[i] < -12.0 || gainsDb[i] > 12.0 ||
          (i > 0 && centersHz[i] <= centersHz[i - 1])) {
        throw ArgumentError('EQ overlay contains an invalid frequency or gain at band $i.');
      }
    }
    final backend = _backend;
    if (backend is! PlaybackDeckEqOverlayBackend) {
      throw UnsupportedError('The active playback backend does not support per-deck EQ overlays.');
    }
    final eqBackend = backend as PlaybackDeckEqOverlayBackend;
    return _run(() => eqBackend.setDeckEqOverlay(
          deck: deck,
          centersHz: List<double>.unmodifiable(centersHz),
          gainsDb: List<double>.unmodifiable(gainsDb),
        ));
  }

  Future<void> clearDeckEqOverlay({required String deck}) {
    _ensureAlive();
    if (deck != 'active' && deck != 'standby') {
      throw ArgumentError.value(deck, 'deck', 'Must be active or standby.');
    }
    final backend = _backend;
    if (backend is! PlaybackDeckEqOverlayBackend) {
      throw UnsupportedError('The active playback backend does not support per-deck EQ overlays.');
    }
    final eqBackend = backend as PlaybackDeckEqOverlayBackend;
    return _run(() => eqBackend.clearDeckEqOverlay(deck: deck));
  }

  Future<void> setVolume(double value) {
    _ensureAlive();
    if (!value.isFinite) {
      throw ArgumentError.value(value, 'value', 'Volume must be finite.');
    }
    return _run(() => _backend.setVolume(value.clamp(0.0, 1.0).toDouble()));
  }

  /// Changes focus-request ownership only on backends that expose the
  /// explicit audio-focus capability. The command shares the runtime lane.
  Future<void> setAudioFocusHandling(bool enabled) {
    _ensureAlive();
    final backend = _backend;
    if (backend is! PlaybackAudioFocusBackend) {
      throw UnsupportedError(
        'The active playback backend does not support audio-focus ownership.',
      );
    }
    final focusBackend = backend as PlaybackAudioFocusBackend;
    return _run(() => focusBackend.setAudioFocusHandling(enabled));
  }

  Future<void> setGainFactors({
    double? trackLevel,
    double? preamp,
    double? sleepFade,
    double? focusDuck,
  }) {
    _ensureAlive();
    final factors = <String, double?>{
      'trackLevel': trackLevel,
      'preamp': preamp,
      'sleepFade': sleepFade,
      'focusDuck': focusDuck,
    };
    for (final entry in factors.entries) {
      final value = entry.value;
      if (value == null) continue;
      final max = entry.key == 'preamp' ? 4.0 : 1.0;
      if (!value.isFinite || value < 0 || value > max) {
        throw ArgumentError.value(
          value,
          entry.key,
          entry.key == 'preamp'
              ? 'Must be finite and between 0 and 4.'
              : 'Must be finite and between 0 and 1.',
        );
      }
    }
    return _run(() => _backend.setGainFactors(
          trackLevel: trackLevel,
          preamp: preamp,
          sleepFade: sleepFade,
          focusDuck: focusDuck,
        ));
  }
  Future<void> setRepeatMode(PlaybackQueueRepeatMode mode) =>
      _run(() => _backend.setRepeatMode(mode));
  Future<void> setShuffleMode(bool enabled) =>
      _run(() => _backend.setShuffleMode(enabled));

  /// Prepares the incoming song on the Media3 standby deck without disturbing
  /// the current deck. Only a backend with native dual-deck support may do this.
  Future<void> preloadNext(
    Song song, {
    int? queueIndex,
    Duration startPosition = Duration.zero,
  }) async {
    _ensureAlive();
    if (startPosition.isNegative) {
      throw ArgumentError.value(
        startPosition,
        'startPosition',
        'Must not be negative.',
      );
    }
    if (_backend is! PlaybackCrossfadeBackend) {
      throw UnsupportedError('This playback backend does not support native crossfade.');
    }

    await _run(() async {
      // Resolve against the queue that actually precedes this command in the
      // serialized lane, not a stale queue captured before a pending load.
      if (queueIndex != null) {
        if (_queue.isEmpty ||
            queueIndex < 0 ||
            queueIndex >= _queue.length ||
            !_sameTrack(_queue[queueIndex], song)) {
          throw ArgumentError.value(
            queueIndex,
            'queueIndex',
            'Must identify the incoming song in the committed queue.',
          );
        }
      }
      final resolvedIndex = queueIndex ?? _resolveIncomingQueueIndex(song);
      if (_queue.isNotEmpty && resolvedIndex != null) {
        await (_backend as PlaybackCrossfadeBackend).preloadNext(
          song,
          queue: _queue,
          startIndex: resolvedIndex,
          startPosition: startPosition,
        );
        return;
      }
      await (_backend as PlaybackCrossfadeBackend).preloadNext(
        song,
        startPosition: startPosition,
      );
    });
  }

  int? _resolveIncomingQueueIndex(Song song) {
    if (_queue.isEmpty) return null;
    final currentIndex = _current.currentQueueIndex ?? -1;
    // Prefer the next matching occurrence after the current item. This preserves
    // queue occurrence identity when a playlist contains the same song twice.
    for (var i = currentIndex + 1; i < _queue.length; i++) {
      if (_sameTrack(_queue[i], song)) return i;
    }
    int? uniqueMatch;
    for (var i = 0; i < _queue.length; i++) {
      if (!_sameTrack(_queue[i], song)) continue;
      if (uniqueMatch != null) return null;
      uniqueMatch = i;
    }
    return uniqueMatch;
  }

  /// Cue a prepared incoming occurrence through the serialized backend lane.
  /// This is deliberately separate from the active-deck seek transport command.
  Future<void> seekStandby({
    required Duration position,
    required String expectedMediaId,
    required int expectedQueueIndex,
  }) async {
    _ensureAlive();
    if (position.isNegative) {
      throw ArgumentError.value(position, 'position', 'Must not be negative.');
    }
    if (expectedMediaId.trim().isEmpty) {
      throw ArgumentError.value(expectedMediaId, 'expectedMediaId', 'Must not be empty.');
    }
    if (expectedQueueIndex < 0 || expectedQueueIndex >= _queue.length ||
        _queue[expectedQueueIndex].id != expectedMediaId ||
        _queue[expectedQueueIndex].filePath.trim().isEmpty) {
      throw ArgumentError.value(expectedQueueIndex, 'expectedQueueIndex',
          'Must identify the expected playable occurrence in the committed queue.');
    }
    final nativeQueueIndex = _queue
        .take(expectedQueueIndex)
        .where((song) => song.filePath.trim().isNotEmpty)
        .length;
    if (_backend is! PlaybackStandbyCueBackend) {
      throw UnsupportedError('This playback backend does not support standby cueing.');
    }
    await _run(() => (_backend as PlaybackStandbyCueBackend).seekStandby(
          position: position,
          expectedMediaId: expectedMediaId,
          expectedQueueIndex: nativeQueueIndex,
        ));
  }

  Future<void> setAutomaticDjPairGains({
    required double activeGain,
    required double standbyGain,
  }) async {
    _ensureAlive();
    final backend = _backend;
    if (backend is! PlaybackAutomaticDjGainBackend) {
      throw UnsupportedError('The active backend does not support automatic DJ pair gain.');
    }
    await _run(() => (backend as PlaybackAutomaticDjGainBackend).setAutomaticDjPairGains(
          activeGain: activeGain,
          standbyGain: standbyGain,
        ));
  }

  Future<void> clearAutomaticDjPairGains() async {
    _ensureAlive();
    final backend = _backend;
    if (backend is! PlaybackAutomaticDjGainBackend) return;
    await _run(() => (backend as PlaybackAutomaticDjGainBackend).clearAutomaticDjPairGains());
  }

  Future<void> setCrossfadeCurve(String curve) async {
    _ensureAlive();
    if (!const {'linear', 'equal_power', 'ease_in', 'ease_out', 'ease_in_out'}.contains(curve)) {
      throw ArgumentError.value(curve, 'curve', 'Unsupported crossfade curve.');
    }
    final backend = _backend;
    if (backend is! PlaybackCrossfadeCurveBackend) {
      throw UnsupportedError('This playback backend does not support selectable crossfade curves.');
    }
    await _run(() => (backend as PlaybackCrossfadeCurveBackend).setCrossfadeCurve(curve));
  }

  Future<void> crossfade({required Duration duration}) async {
    _ensureAlive();
    if (duration < const Duration(milliseconds: 250) ||
        duration > const Duration(seconds: 15)) {
      throw ArgumentError.value(duration, 'duration', 'Must be between 250 ms and 15 s.');
    }
    if (_backend is! PlaybackCrossfadeBackend) {
      throw UnsupportedError('This playback backend does not support native crossfade.');
    }
    await _run(() => (_backend as PlaybackCrossfadeBackend).crossfade(duration: duration));
  }

  Future<void> enableDjDualDeckMode() => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support persistent DJ decks.');
        }
        await (backend as PlaybackDjDeckBackend).enableDjDualDeckMode();
      });

  Future<void> disableDjDualDeckMode() => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support persistent DJ decks.');
        }
        await (backend as PlaybackDjDeckBackend).disableDjDualDeckMode();
      });

  Future<void> setDjCrossfader(double position) => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support a DJ crossfader.');
        }
        await (backend as PlaybackDjDeckBackend).setDjCrossfader(position);
      });

  Future<void> setDjDeckChannelGain({
    required String deckId,
    required double gain,
  }) => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support DJ channel gain.');
        }
        await (backend as PlaybackDjDeckBackend).setDjDeckChannelGain(
          deckId: deckId,
          gain: gain,
        );
      });

  Future<void> loadDjDeck(String deckId, List<Song> songs, {int startIndex = 0}) =>
      _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support independent DJ deck queues.');
        }
        await (backend as PlaybackDjDeckBackend).loadDjDeck(deckId, songs, startIndex: startIndex);
      });

  Future<void> playDjDeck(String deckId) => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support independent DJ deck transport.');
        }
        await (backend as PlaybackDjDeckBackend).playDjDeck(deckId);
      });

  Future<void> pauseDjDeck(String deckId) => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support independent DJ deck transport.');
        }
        await (backend as PlaybackDjDeckBackend).pauseDjDeck(deckId);
      });

  Future<void> clearDjDeck(String deckId) => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support clearing DJ decks.');
        }
        await (backend as PlaybackDjDeckBackend).clearDjDeck(deckId);
      });

  Future<void> setDjDeckPlaybackParameters({
    required String deckId,
    required double speed,
    required double pitch,
  }) => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support physical DJ deck tempo.');
        }
        await (backend as PlaybackDjDeckBackend).setDjDeckPlaybackParameters(
          deckId: deckId,
          speed: speed,
          pitch: pitch,
        );
      });

  Future<void> setDjDeckEq({
    required String deckId,
    required List<double> gainsDb,
  }) => _run(() async {
        if (deckId != 'A' && deckId != 'B') {
          throw ArgumentError.value(deckId, 'deckId', 'Must be A or B.');
        }
        if (gainsDb.length != 3 ||
            gainsDb.any((gain) => !gain.isFinite || gain < -12.0 || gain > 12.0)) {
          throw ArgumentError('DJ EQ requires three finite gains from -12 to +12 dB.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support physical DJ deck EQ.');
        }
        await (backend as PlaybackDjDeckBackend).setDjDeckEq(
          deckId: deckId,
          gainsDb: List<double>.unmodifiable(gainsDb),
        );
      });

  Future<void> clearDjDeckEq({required String deckId}) => _run(() async {
        if (deckId != 'A' && deckId != 'B') {
          throw ArgumentError.value(deckId, 'deckId', 'Must be A or B.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support physical DJ deck EQ.');
        }
        await (backend as PlaybackDjDeckBackend).clearDjDeckEq(deckId: deckId);
      });

  Future<void> setDjDeckFilter({required String deckId, required int type, required double cutoffHz}) => _run(() async {
    if ((deckId != 'A' && deckId != 'B') || !const [0, 3, 4].contains(type) || !cutoffHz.isFinite || cutoffHz < 40 || cutoffHz > 18000) {
      throw ArgumentError('DJ filter requires physical deck A/B, type 0/3/4 and cutoff 40–18000 Hz.');
    }
    final backend = _backend;
    if (backend is! PlaybackDjDeckBackend) throw UnsupportedError('The active backend does not support DJ filters.');
    await (backend as PlaybackDjDeckBackend).setDjDeckFilter(deckId: deckId, type: type, cutoffHz: cutoffHz);
  });

  Future<void> setDjDeckLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required String expectedMediaId,
  }) => _run(() async {
        if ((deckId != 'A' && deckId != 'B') || start.isNegative ||
            end <= start || end - start < const Duration(milliseconds: 120) ||
            expectedMediaId.trim().isEmpty) {
          throw ArgumentError('DJ loop requires a physical deck, ordered points at least 120 ms apart and a track identity.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support native DJ looping.');
        }
        await (backend as PlaybackDjDeckBackend).setDjDeckLoopRange(
          deckId: deckId,
          start: start,
          end: end,
          expectedMediaId: expectedMediaId,
        );
      });

  Future<bool> isDjScratchReleaseInFlight({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _ensureAlive();
    if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty) {
      throw ArgumentError('Scratch release state requires a physical deck and media identity.');
    }
    final backend = _backend;
    if (backend is! PlaybackDjScratchReleaseBackend) return false;
    return (backend as PlaybackDjScratchReleaseBackend).isDjScratchReleaseInFlight(
      deckId: deckId,
      expectedMediaId: expectedMediaId,
    );
  }

  Future<Duration?> getDjScratchCursor({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _ensureAlive();
    if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty) {
      throw ArgumentError('Scratch cursor requires a physical deck and media identity.');
    }
    final backend = _backend;
    if (backend is! PlaybackDjScratchReleaseBackend) return null;
    return (backend as PlaybackDjScratchReleaseBackend).getDjScratchCursor(
      deckId: deckId,
      expectedMediaId: expectedMediaId,
    );
  }

  Future<void> beginDjScratchReleaseCapture({
    required String deckId,
    required String expectedMediaId,
  }) => _run(() async {
        if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty) {
          throw ArgumentError('Scratch capture requires a physical deck and track identity.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjScratchReleaseBackend) {
          throw UnsupportedError('The active backend does not support scratch release capture.');
        }
        await (backend as PlaybackDjScratchReleaseBackend).beginDjScratchReleaseCapture(
          deckId: deckId,
          expectedMediaId: expectedMediaId,
        );
      });

  Future<void> transferDjScratchReleaseTail({
    required String deckId,
    required String expectedMediaId,
  }) => _run(() async {
        if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty) {
          throw ArgumentError('Scratch transfer requires a physical deck and track identity.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjScratchReleaseBackend) {
          throw UnsupportedError('The active backend does not support scratch release transfer.');
        }
        await (backend as PlaybackDjScratchReleaseBackend).transferDjScratchReleaseTail(
          deckId: deckId,
          expectedMediaId: expectedMediaId,
        );
      });

  Future<void> requestDjScratchRelease({
    required String deckId,
    required String expectedMediaId,
    required Duration cursor,
  }) => _run(() async {
        if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty || cursor.isNegative) {
          throw ArgumentError('Scratch release requires a physical deck, track identity and nonnegative cursor.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjScratchReleaseBackend) {
          throw UnsupportedError('The active backend does not support scratch release handoff.');
        }
        await (backend as PlaybackDjScratchReleaseBackend).requestDjScratchRelease(
          deckId: deckId,
          expectedMediaId: expectedMediaId,
          cursor: cursor,
        );
      });

  Future<void> abortDjScratchReleaseCapture() => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjScratchReleaseBackend) {
          throw UnsupportedError('The active backend does not support scratch release abort.');
        }
        await (backend as PlaybackDjScratchReleaseBackend).abortDjScratchReleaseCapture();
      });

  Future<bool> isDjScratchControlReady({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _ensureAlive();
    if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty) {
      throw ArgumentError('Scratch readiness requires a physical deck and media identity.');
    }
    final backend = _backend;
    if (backend is! PlaybackDjScratchReadinessBackend) return false;
    return (backend as PlaybackDjScratchReadinessBackend).isDjScratchControlReady(
      deckId: deckId,
      expectedMediaId: expectedMediaId,
    );
  }

  Future<void> setDjScratchControl({
    required String deckId,
    required String expectedMediaId,
    required bool active,
    required double velocity,
    required Duration anchor,
  }) => _run(() async {
        if ((deckId != 'A' && deckId != 'B') ||
            expectedMediaId.trim().isEmpty || !velocity.isFinite ||
            velocity.abs() > 4.0 || anchor.isNegative) {
          throw ArgumentError('Scratch control requires a physical deck, track identity, finite velocity within ±4x and a nonnegative anchor.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjScratchBackend) {
          throw UnsupportedError('The active backend does not support native DJ scratch control.');
        }
        await (backend as PlaybackDjScratchBackend).setDjScratchControl(
          deckId: deckId,
          expectedMediaId: expectedMediaId,
          active: active,
          velocity: velocity,
          anchor: anchor,
        );
      });

  Future<void> setAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
    required int mode,
    required double wet,
    required double feedback,
    required double delayMs,
    required double rateHz,
  }) => _run(() async {
        if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty ||
            mode < 0 || mode > 3 ||
            !wet.isFinite || wet < 0 || wet > 0.7 ||
            !feedback.isFinite || feedback < 0 || feedback > 0.65 ||
            !delayMs.isFinite || delayMs < 40 || delayMs > 650 ||
            !rateHz.isFinite || rateHz < 0.05 || rateHz > 3) {
          throw ArgumentError('Automatic DJ FX requires a physical deck, identity and bounded parameters.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support automatic PCM DJ effects.');
        }
        await (backend as PlaybackDjDeckBackend).setAutomaticDjFx(
          deckId: deckId,
          expectedMediaId: expectedMediaId,
          mode: mode,
          wet: wet,
          feedback: feedback,
          delayMs: delayMs,
          rateHz: rateHz,
        );
      });

  Future<void> clearAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
  }) => _run(() async {
        if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty) {
          throw ArgumentError('Automatic DJ FX clear requires a physical deck and media identity.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) return;
        await (backend as PlaybackDjDeckBackend).clearAutomaticDjFx(
          deckId: deckId,
          expectedMediaId: expectedMediaId,
        );
      });

  Future<void> setAutomaticDjLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required Duration triggerAt,
    required int repeatCount,
    required String expectedMediaId,
  }) => _run(() async {
        if ((deckId != 'A' && deckId != 'B') || start.isNegative ||
            end <= start || end - start < const Duration(milliseconds: 120) ||
            triggerAt < start || triggerAt > end ||
            repeatCount < 1 || repeatCount > 2 || expectedMediaId.trim().isEmpty) {
          throw ArgumentError('Automatic DJ loop requires valid points, trigger, bounded repeats and track identity.');
        }
        final backend = _backend;
        if (backend is! PlaybackAutomaticDjLoopBackend) {
          throw UnsupportedError('The active backend does not support automatic Media3 looping.');
        }
        await (backend as PlaybackAutomaticDjLoopBackend).setAutomaticDjLoopRange(
          deckId: deckId,
          start: start,
          end: end,
          triggerAt: triggerAt,
          repeatCount: repeatCount,
          expectedMediaId: expectedMediaId,
        );
      });

  Future<void> clearDjDeckLoop({required String deckId}) => _run(() async {
        if (deckId != 'A' && deckId != 'B') {
          throw ArgumentError.value(deckId, 'deckId', 'Must be A or B.');
        }
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support native DJ looping.');
        }
        await (backend as PlaybackDjDeckBackend).clearDjDeckLoop(deckId: deckId);
      });

  Future<void> seekDjDeck({
    required String deckId,
    required Duration position,
    required String expectedMediaId,
  }) => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackDjDeckBackend) {
          throw UnsupportedError('The active backend does not support independent DJ deck seeking.');
        }
        await (backend as PlaybackDjDeckBackend).seekDjDeck(
          deckId: deckId,
          position: position,
          expectedMediaId: expectedMediaId,
        );
      });

  Future<void> cancelCrossfade() async {
    _ensureAlive();
    if (_backend is! PlaybackCrossfadeBackend) {
      throw UnsupportedError('This playback backend does not support native crossfade.');
    }
    await _run(() => (_backend as PlaybackCrossfadeBackend).cancelCrossfade());
  }

  /// Auditions two clips without mutating canonical playback state.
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
  }) => _runPreview(() async {
    if (!DjTransitionPreviewContract.supportsStrategyName(strategy)) {
      throw ArgumentError.value(strategy, 'strategy', 'Unsupported transition preview strategy.');
    }
    if (!const {'transition', 'outgoing', 'incoming'}.contains(mode)) {
      throw ArgumentError.value(mode, 'mode', 'Unsupported transition preview mode.');
    }
    if (outgoingStart.isNegative || incomingStart.isNegative ||
        duration < const Duration(seconds: 2) || duration > const Duration(seconds: 15)) {
      throw ArgumentError('Invalid transition preview cue or duration.');
    }
    if (sfxUri != null &&
        (!sfxUri.hasScheme ||
            !const {'asset', 'file', 'content', 'http', 'https'}.contains(sfxUri.scheme) ||
            mode != 'transition' ||
            sfxDurationMs <= 0 || sfxDurationMs > 30000 ||
            sfxTriggerOffsetMs < 0 || sfxTriggerOffsetMs >= duration.inMilliseconds ||
            !sfxGain.isFinite || sfxGain < 0 || sfxGain > 0.12 ||
            sfxFadeInMs < 0 || sfxFadeOutMs < 0 ||
            sfxFadeInMs > sfxDurationMs || sfxFadeOutMs > sfxDurationMs ||
            sfxFadeInMs + sfxFadeOutMs > sfxDurationMs)) {
      throw ArgumentError('Invalid transition preview SFX cue or gain envelope.');
    }
    final backend = _backend;
    if (backend is! PlaybackTransitionPreviewBackend) {
      throw UnsupportedError('The active backend has no isolated transition preview.');
    }
    await (backend as PlaybackTransitionPreviewBackend).playTransitionPreview(
      outgoingUri: outgoingUri, incomingUri: incomingUri,
      outgoingStart: outgoingStart, incomingStart: incomingStart, duration: duration,
      strategy: strategy, mode: mode, sfxUri: sfxUri,
      sfxDurationMs: sfxDurationMs,
      sfxTriggerOffsetMs: sfxTriggerOffsetMs,
      sfxGain: sfxGain,
      sfxFadeInMs: sfxFadeInMs,
      sfxFadeOutMs: sfxFadeOutMs,
    );
  });

  Future<void> stopTransitionPreview() => _runPreview(() async {
    final backend = _backend;
    if (backend is PlaybackTransitionPreviewBackend) {
      await (backend as PlaybackTransitionPreviewBackend).stopTransitionPreview();
    }
  });

  Future<void> pauseTransitionPreview() => _runPreview(() async {
    final backend = _backend;
    if (backend is! PlaybackTransitionPreviewBackend) {
      throw UnsupportedError('The active backend has no isolated transition preview.');
    }
    await (backend as PlaybackTransitionPreviewBackend).pauseTransitionPreview();
  });

  Future<void> resumeTransitionPreview() => _runPreview(() async {
    final backend = _backend;
    if (backend is! PlaybackTransitionPreviewBackend) {
      throw UnsupportedError('The active backend has no isolated transition preview.');
    }
    await (backend as PlaybackTransitionPreviewBackend).resumeTransitionPreview();
  });

  Future<void> seekTransitionPreview(Duration position) => _runPreview(() async {
    if (position.isNegative) {
      throw ArgumentError.value(position, 'position', 'Preview position must be non-negative.');
    }
    final backend = _backend;
    if (backend is! PlaybackTransitionPreviewBackend) {
      throw UnsupportedError('The active backend has no isolated transition preview.');
    }
    await (backend as PlaybackTransitionPreviewBackend).seekTransitionPreview(position);
  });

  /// Dispatches auxiliary sample playback on the same serialized native
  /// command lane as transport and deck effects.
  Future<void> playAuxiliarySound(
    Uri uri, {
    required double volume,
    Duration startPosition = Duration.zero,
    Duration? endPosition,
  }) => _run(() async {
        if (!volume.isFinite || volume < 0.0 || volume > 1.0) {
          throw ArgumentError.value(volume, 'volume', 'Must be finite and between 0 and 1.');
        }
        if (startPosition.isNegative ||
            (endPosition != null && (endPosition.isNegative || endPosition <= startPosition))) {
          throw ArgumentError('Auxiliary clip end must be greater than its non-negative start.');
        }
        final backend = _backend;
        if (backend is! PlaybackAuxiliaryEffectsBackend) {
          throw UnsupportedError('The playback backend has no auxiliary-effects capability.');
        }
        await (backend as PlaybackAuxiliaryEffectsBackend).playAuxiliarySound(
          uri,
          volume: volume,
          startPosition: startPosition,
          endPosition: endPosition,
        );
      });

  Future<void> playVoiceCueSound(Uri uri, {double volume = 1.0}) => _run(() async {
        if (!uri.hasScheme || !volume.isFinite || volume < 0.0 || volume > 1.0) {
          throw ArgumentError('Voice cue requires a supported URI and volume between 0 and 1.');
        }
        final backend = _backend;
        if (backend is! PlaybackVoiceCueBackend) {
          throw UnsupportedError('The playback backend has no isolated voice-cue capability.');
        }
        await (backend as PlaybackVoiceCueBackend).playVoiceCueSound(uri, volume: volume);
      });

  Future<void> stopVoiceCueSound() => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackVoiceCueBackend) {
          throw UnsupportedError('The playback backend has no isolated voice-cue capability.');
        }
        await (backend as PlaybackVoiceCueBackend).stopVoiceCueSound();
      });

  Future<void> setAuxiliarySoundVolume(double volume) => _run(() async {
        if (!volume.isFinite || volume < 0.0 || volume > 1.0) {
          throw ArgumentError.value(volume, 'volume', 'Must be finite and between 0 and 1.');
        }
        final backend = _backend;
        if (backend is! PlaybackAuxiliaryEffectsBackend) {
          throw UnsupportedError('The playback backend has no auxiliary-effects capability.');
        }
        await (backend as PlaybackAuxiliaryEffectsBackend).setAuxiliarySoundVolume(volume);
      });

  Future<void> stopAuxiliarySound() => _run(() async {
        final backend = _backend;
        if (backend is! PlaybackAuxiliaryEffectsBackend) {
          throw UnsupportedError('The playback backend has no auxiliary-effects capability.');
        }
        await (backend as PlaybackAuxiliaryEffectsBackend).stopAuxiliarySound();
      });

  Future<void> _run(Future<void> Function() command) {
    _ensureAlive();
    final result = _commandTail.then((_) {
      _ensureAlive();
      return command();
    });
    // Keep the lane usable after one failed command while still returning that
    // failure to the caller that issued it.
    _commandTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  /// Serializes isolated preview commands independently from canonical queue
  /// and transport commands. Runtime disposal can therefore finish preview
  /// teardown without waiting for an unrelated, potentially blocked queue load.
  Future<void> _runPreview(Future<void> Function() command) {
    _ensureAlive();
    final result = _previewCommandTail.then((_) {
      _ensureAlive();
      return command();
    });
    _previewCommandTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  void _acceptSnapshot(PlaybackSnapshot snapshot) {
    if (_disposed) return;
    final index = Media3MusicProviderAdapter.resolveCurrentQueueIndex(
      _queue,
      mediaId: snapshot.mediaId,
      playableIndex: snapshot.currentQueueIndex,
    );
    final song = index == null ? null : _queue[index];
    _current = Media3RuntimeState(
      snapshot: snapshot,
      currentSong: song,
      currentQueueIndex: index,
    );
    if (!_states.isClosed) _states.add(_current);
  }

  void _ensureAlive() {
    if (_disposed) throw StateError('Media3PlaybackRuntime is disposed.');
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    // Wait only for isolated preview commands, not unrelated queue/transport
    // work that may be blocked on native I/O. Then stop preview decks before
    // releasing the runtime's state subscription.
    await _previewCommandTail;
    final backend = _backend;
    if (backend is PlaybackTransitionPreviewBackend) {
      try {
        await (backend as PlaybackTransitionPreviewBackend).stopTransitionPreview();
      } catch (_) {
        // Runtime disposal must still release its subscription and state stream.
      }
    }
    await _subscription?.cancel();
    await _states.close();
  }
}

class Media3RuntimeState {
  const Media3RuntimeState({
    required this.snapshot,
    required this.currentSong,
    required this.currentQueueIndex,
  });

  const Media3RuntimeState.empty()
      : snapshot = null,
        currentSong = null,
        currentQueueIndex = null;

  final PlaybackSnapshot? snapshot;
  final Song? currentSong;
  final int? currentQueueIndex;

  bool get isPlaying => snapshot?.isPlaying ?? false;
  Duration get position => snapshot?.position ?? Duration.zero;
  Duration? get duration => snapshot?.duration;
  bool get connected => snapshot?.connected ?? false;
  bool get hasError => snapshot?.hasError ?? false;
  String? get error => snapshot?.error;
}
