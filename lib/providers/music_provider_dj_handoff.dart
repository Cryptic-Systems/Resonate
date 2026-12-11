part of 'music_provider.dart';

/// Apply tempo correction only when both beat grids are trustworthy and
/// genuinely close. A plausible but wrong BPM octave can otherwise produce
/// a severe slow-motion / granular-sounding incoming deck on cross-genre pairs.
DjTempoStretchPlan? _safeProfileTempoStretch(
  DjTrackProfile outgoing,
  DjTrackProfile incoming, {
  required DjTransitionCandidate candidate,
  required int maxStretchPercent,
}) {
  final a = outgoing.beatGrid;
  final b = incoming.beatGrid;
  if (!a.usable ||
      !b.usable ||
      candidate.risks.contains(DjRiskType.tempoInstability)) {
    return null;
  }

  return computeSafeTempoStretch(
    bpmA: a.bpm!,
    bpmB: b.bpm!,
    confidenceA: a.confidence,
    confidenceB: b.confidence,
    maxStretchPercent: maxStretchPercent,
  );
}
/// A standby deck prepared for an explicit operator handoff. Queue occurrence
/// identity is retained so duplicate song IDs cannot silently retarget Deck B.
class ManualDjPreparedDeck {
  const ManualDjPreparedDeck({
    required this.outgoingSong,
    required this.incomingSong,
    required this.outgoingQueueIndex,
    required this.incomingQueueIndex,
    required this.cuePosition,
  });

  final Song outgoingSong;
  final Song incomingSong;
  final int outgoingQueueIndex;
  final int incomingQueueIndex;
  final Duration cuePosition;

  ManualDjPreparedDeck withCue(Duration value) => ManualDjPreparedDeck(
        outgoingSong: outgoingSong,
        incomingSong: incomingSong,
        outgoingQueueIndex: outgoingQueueIndex,
        incomingQueueIndex: incomingQueueIndex,
        cuePosition: value,
      );
}

class _DjSessionReturnState {
  _DjSessionReturnState({
    required List<Song> queue,
    required this.queueIndex,
    required this.position,
    required this.repeatMode,
    required this.shuffleEnabled,
    required this.wasPlaying,
  }) : queue = List<Song>.unmodifiable(queue);

  final List<Song> queue;
  final int queueIndex;
  final Duration position;
  final PlaybackRepeatMode repeatMode;
  final bool shuffleEnabled;
  final bool wasPlaying;
}

extension MusicProviderDjHandoff on MusicProvider {

  Future<T> _runDjDeckCommand<T>(
    String command,
    Future<T> Function(PlaybackDjDeckSession session) action,
  ) async {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) {
      throw StateError('Start the shared Media3 session before using DJ decks.');
    }
    if (session is! PlaybackDjDeckSession) {
      throw UnsupportedError('The active playback session does not expose independent DJ decks.');
    }
    final lease = await playbackControlArbiter.acquire(
      owner: 'dj_deck_operator',
      priority: PlaybackControlPriority.interactive,
      onRevoked: (revocation) async {
        if (revocation.reason == PlaybackControlRevocationReason.released) return;
        // The arbiter may have renewed this owner for several slider/transport
        // writes. Drain every accepted command before a higher-priority owner
        // is granted, not just the first command's future.
        while (_djDeckCommandsInFlight.isNotEmpty) {
          await Future.wait(_djDeckCommandsInFlight.toList(growable: false));
        }
      },
    );
    if (lease == null) {
      throw StateError('DJ deck control is busy; no deck command was sent.');
    }
    try {
      if (!lease.authorizeWrite('dj_deck:$command')) {
        throw StateError('DJ deck control authority expired; no deck command was sent.');
      }
      // Authority may have been queued behind another owner's cleanup. The
      // provider can be disposed while that acquisition is waiting, so recheck
      // lifecycle state immediately before registering and dispatching native
      // work. A stale session must never receive a post-disposal deck command.
      if (_disposed ||
          !_media3ProviderSessionActive ||
          !identical(_media3ProviderSession, session)) {
        throw StateError('The DJ playback provider is no longer active; no deck command was sent.');
      }
      final settled = Completer<void>();
      _djDeckCommandsInFlight.add(settled.future);
      try {
        return await action(session as PlaybackDjDeckSession);
      } finally {
        if (!settled.isCompleted) settled.complete();
        _djDeckCommandsInFlight.remove(settled.future);
      }
    } finally {
      await lease.release();
    }
  }

  /// Starts a fresh, empty DJ session while retaining a return snapshot of
  /// Player's queue, current occurrence, position and playback preferences.
  /// Player audio is paused before either physical deck is repurposed.
  Future<void> _runDjSessionLifecycle(Future<void> Function() operation) {
    final result = _djSessionLifecycleTail.then((_) => operation());
    _djSessionLifecycleTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return result;
  }

  Future<void> beginDjSession() =>
      _runDjSessionLifecycle(_beginDjSession);

  Future<void> _beginDjSession() async {
    if (_djSessionReturnState != null) {
      throw StateError('A previous DJ session has not completed its Player return.');
    }
    await prepareMedia3ProviderSession();
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive ||
        session is! PlaybackDjDeckSession) {
      throw StateError('The shared Media3 session cannot start a DJ session.');
    }

    final wasPlaying = session.isPlaying;
    // Route the Player stop through MusicProvider's canonical transport lane
    // so pending automatic work is cancelled and media focus is relinquished
    // before the physical players become DJ decks.
    await pause(source: 'experience_switch');
    if (session is PlaybackStateRefreshSession) {
      await (session as PlaybackStateRefreshSession).refreshState();
    }
    _djSessionReturnState = _DjSessionReturnState(
      queue: _queue,
      queueIndex: _queueIndex,
      position: session.position,
      repeatMode: _repeatMode,
      shuffleEnabled: _shuffleEnabled,
      wasPlaying: wasPlaying,
    );

    try {
      await enableDjDualDeckMode();
      // DJ starts with two empty physical decks. The saved Player queue is
      // held in MusicProvider and is not copied into either DJ deck.
      await clearDjDeck('A');
      await clearDjDeck('B');
    } catch (_) {
      try {
        await _endDjSession();
      } catch (recoveryError) {
        debugPrint('DJ session start rollback was incomplete: $recoveryError');
      }
      rethrow;
    }
  }

  /// Query the native continuous-PCM route before the jog gesture uses it.
  /// A false result preserves the existing preview-and-seek behavior.
  Future<bool> isDjScratchControlReady({
    required String deckId,
    required String expectedMediaId,
  }) async {
    final session = _media3ProviderSession;
    if (session is! PlaybackDjScratchReadinessSession) return false;
    return (session as PlaybackDjScratchReadinessSession).isDjScratchControlReady(
      deckId: deckId,
      expectedMediaId: expectedMediaId,
    );
  }

  /// Resolve the current audible source-media position from Media3's sink clock.
  /// Before a scratch cursor exists, this is the only safe anchor for the PCM history.
  Future<Duration?> getDjScratchCursor({
    required String deckId,
    required String expectedMediaId,
  }) async {
    final session = _media3ProviderSession;
    if (session is! PlaybackDjScratchReleaseSession) return null;
    return (session as PlaybackDjScratchReleaseSession).getDjScratchCursor(
      deckId: deckId,
      expectedMediaId: expectedMediaId,
    );
  }

  /// Publish signed platter velocity to the native timestamped PCM control path.
  /// The native renderer remains fail-closed until its production gate is enabled.
  Future<void> setDjScratchControl({
    required String deckId,
    required String expectedMediaId,
    required bool active,
    required double velocity,
    required Duration anchor,
  }) => _runDjDeckCommand<void>(
        'scratch_control_$deckId',
        (session) async {
          final scratchSession = session as Object;
          if (scratchSession is! PlaybackDjScratchSession) {
            throw UnsupportedError('The active playback session does not expose native scratch control.');
          }
          await scratchSession.setDjScratchControl(
            deckId: deckId,
            expectedMediaId: expectedMediaId,
            active: active,
            velocity: velocity,
            anchor: anchor,
          );
        },
      );

  /// Prepare the bounded post-DSP PCM tail before a future live scratch gesture.
  /// This API is intentionally separate from jog seeking; callers must not arm
  /// it unless the native continuous-PCM renderer is active and validated.
  Future<void> beginDjScratchReleaseCapture({
    required String deckId,
    required String expectedMediaId,
  }) => _runDjDeckCommand<void>(
        'scratch_capture_begin_$deckId',
        (session) async {
          final scratchSession = session as Object;
          if (scratchSession is! PlaybackDjScratchReleaseSession) {
            throw UnsupportedError('The active playback session does not expose scratch release capture.');
          }
          await scratchSession.beginDjScratchReleaseCapture(
            deckId: deckId,
            expectedMediaId: expectedMediaId,
          );
        },
      );

  /// Transfer the sealed PCM tail to the verified route-bound release renderer.
  Future<void> transferDjScratchReleaseTail({
    required String deckId,
    required String expectedMediaId,
  }) => _runDjDeckCommand<void>(
        'scratch_capture_transfer_$deckId',
        (session) async {
          final scratchSession = session as Object;
          if (scratchSession is! PlaybackDjScratchReleaseSession) {
            throw UnsupportedError('The active playback session does not expose scratch release transfer.');
          }
          await scratchSession.transferDjScratchReleaseTail(
            deckId: deckId,
            expectedMediaId: expectedMediaId,
          );
        },
      );

  /// Return the native deck to the frozen platter cursor after tail transfer.
  Future<void> requestDjScratchRelease({
    required String deckId,
    required String expectedMediaId,
    required Duration cursor,
  }) => _runDjDeckCommand<void>(
        'scratch_release_$deckId',
        (session) async {
          final scratchSession = session as Object;
          if (scratchSession is! PlaybackDjScratchReleaseSession) {
            throw UnsupportedError('The active playback session does not expose scratch release handoff.');
          }
          await scratchSession.requestDjScratchRelease(
            deckId: deckId,
            expectedMediaId: expectedMediaId,
            cursor: cursor,
          );
        },
      );

  Future<void> abortDjScratchReleaseCapture() => _runDjDeckCommand<void>(
        'scratch_capture_abort',
        (session) async {
          final scratchSession = session as Object;
          if (scratchSession is! PlaybackDjScratchReleaseSession) {
            throw UnsupportedError('The active playback session does not expose scratch release abort.');
          }
          await scratchSession.abortDjScratchReleaseCapture();
        },
      );

  Future<void> enableDjDualDeckMode() async {
    _djDualDeckModeRequested = true;
    try {
      await cancelPreparedManualDjDeck();
      await _runDjDeckCommand<void>(
        'enable_mode',
        (session) => session.enableDjDualDeckMode(),
      );
    } catch (_) {
      _djDualDeckModeRequested = false;
      rethrow;
    }
    final session = _media3ProviderSession;
    if (session is PlaybackStateRefreshSession) {
      // Native mode is already committed. A failed readback must not reopen
      // Player automation; the state stream will reconcile on its next tick.
      try {
        await (session as PlaybackStateRefreshSession).refreshState();
      } catch (_) {}
    }
  }

  Future<void> disableDjDualDeckMode() async {
    await _runDjDeckCommand<void>(
      'disable_mode',
      (session) => session.disableDjDualDeckMode(),
    );
    _djDualDeckModeRequested = false;
    final session = _media3ProviderSession;
    if (session is PlaybackStateRefreshSession) {
      try {
        await (session as PlaybackStateRefreshSession).refreshState();
      } catch (_) {}
    }
  }

  Future<void> loadDjDeck(
    String deckId,
    List<Song> songs, {
    int startIndex = 0,
  }) =>
      _runDjDeckCommand<void>(
        'load_$deckId',
        (session) => session.loadDjDeck(deckId, songs, startIndex: startIndex),
      );

  Future<void> playDjDeck(String deckId) =>
      _runDjDeckCommand<void>(
        'play_$deckId',
        (session) => session.playDjDeck(deckId),
      );

  Future<void> pauseDjDeck(String deckId) =>
      _runDjDeckCommand<void>(
        'pause_$deckId',
        (session) => session.pauseDjDeck(deckId),
      );

  Future<void> clearDjDeck(String deckId) =>
      _runDjDeckCommand<void>(
        'clear_$deckId',
        (session) => session.clearDjDeck(deckId),
      );

  Future<void> setDjDeckPlaybackParameters({
    required String deckId,
    required double speed,
    required double pitch,
  }) {
    if ((deckId != 'A' && deckId != 'B') ||
        !speed.isFinite || !pitch.isFinite ||
        speed < 0.94 || speed > 1.06 ||
        pitch < 0.94 || pitch > 1.06) {
      throw ArgumentError('DJ deck tempo and pitch must remain within the ±6% performance limit.');
    }
    return _runDjDeckCommand<void>(
      'tempo_$deckId',
      (session) => session.setDjDeckPlaybackParameters(
        deckId: deckId,
        speed: speed,
        pitch: pitch,
      ),
    );
  }

  Future<void> endDjSession() =>
      _runDjSessionLifecycle(_endDjSession);

  Future<void> _endDjSession() async {
    final session = _media3ProviderSession;
    final returnState = _djSessionReturnState;
    if (session == null || !_media3ProviderSessionActive ||
        session is! PlaybackDjDeckSession) {
      return;
    }
    final modeActive = _djDualDeckModeRequested ||
        _media3ShadowState?.djDualDeckMode == true;
    if (!modeActive && returnState == null) return;

    if (modeActive) {
      try {
        await cancelPreparedManualDjDeck();
      } catch (error) {
        debugPrint('DJ prepared-deck cancellation during exit failed: $error');
      }
      try {
        await _runDjDeckCommand<void>(
          'cancel_transition',
          (_) => session.cancelCrossfade(),
        );
      } catch (error) {
        debugPrint('DJ transition cancellation during exit failed: $error');
      }
      for (final deck in const ['A', 'B']) {
        try {
          await clearDjDeck(deck);
        } catch (error) {
          debugPrint('DJ Deck $deck cleanup deferred to native mode teardown: $error');
        }
      }
      try {
        await disableDjDualDeckMode();
        _djDeckEqGains['A'] = const [0.0, 0.0, 0.0];
        _djDeckEqGains['B'] = const [0.0, 0.0, 0.0];
        _djDeckFilterTypes['A'] = 0;
        _djDeckFilterTypes['B'] = 0;
        _djDeckFilterCutoffs['A'] = 1000.0;
        _djDeckFilterCutoffs['B'] = 1000.0;
      } catch (error) {
        debugPrint('DJ dual-deck mode teardown failed: $error');
      }
      if (session is PlaybackStateRefreshSession) {
        try {
          await (session as PlaybackStateRefreshSession).refreshState();
        } catch (_) {}
      }
    }

    final modeStillActive = _djDualDeckModeRequested ||
        _media3ShadowState?.djDualDeckMode == true;
    if (modeStillActive) {
      throw StateError(
        'DJ session could not be safely closed. Player queue was not restored.',
      );
    }

    if (returnState == null) return;
    try {
      // Restore the original Player queue only after native DJ mode is down.
      // This replaces any remaining deck-local queue and never auto-resumes
      // playback; the listener explicitly presses Play in Player.
      _queueStore.replace(
        returnState.queue,
        index: returnState.queueIndex,
      );
      _repeatMode = returnState.repeatMode;
      _shuffleEnabled = returnState.shuffleEnabled;

      if (_queue.isEmpty) {
        await session.clearQueue();
      } else {
        await session.loadQueue(_queue, startIndex: _queueIndex);
      }
      await session.setRepeatMode(switch (_repeatMode) {
        PlaybackRepeatMode.one => PlaybackQueueRepeatMode.one,
        PlaybackRepeatMode.all => PlaybackQueueRepeatMode.all,
        PlaybackRepeatMode.off => PlaybackQueueRepeatMode.off,
      });
      await session.setShuffleMode(effectiveShuffleEnabled);

      if (session is PlaybackStateRefreshSession) {
        await (session as PlaybackStateRefreshSession).refreshState();
      }
      if (_queue.isNotEmpty && returnState.position > Duration.zero) {
        var target = returnState.position;
        final duration = session.duration;
        if (duration != null && duration > Duration.zero && target >= duration) {
          target = duration - const Duration(milliseconds: 1);
        }
        if (target > Duration.zero) await session.seek(target);
      }
      await session.setAudioFocusHandling(true);
      if (session is PlaybackStateRefreshSession) {
        await (session as PlaybackStateRefreshSession).refreshState();
      }
      await _persistQueue();
      _djSessionReturnState = null;
      unawaited(ResonateDiagnostics.record('dj_session_player_queue_restored', {
        'queueLength': _queue.length,
        'queueIndex': _queueIndex,
        'positionMs': returnState.position.inMilliseconds,
        'wasPlayingBeforeDj': returnState.wasPlaying,
        'autoResumed': false,
      }));
      notifyListeners();
    } catch (error) {
      // Keep the return snapshot so a later safe cleanup attempt can retry.
      throw StateError('Player queue restoration failed: $error');
    }
  }


  Future<void> seekDjDeck({
    required String deckId,
    required Duration position,
    required String expectedMediaId,
  }) =>
      _runDjDeckCommand<void>(
        'seek_$deckId',
        (session) => session.seekDjDeck(
          deckId: deckId,
          position: position,
          expectedMediaId: expectedMediaId,
        ),
      );

  Future<void> setDjDeckEq({
    required String deckId,
    required List<double> gainsDb,
  }) {
    if ((deckId != 'A' && deckId != 'B') ||
        gainsDb.length != 3 ||
        gainsDb.any((gain) => !gain.isFinite || gain < -12.0 || gain > 12.0)) {
      throw ArgumentError('DJ EQ requires deck A/B and three gains from -12 to +12 dB.');
    }
    return _runDjDeckCommand<void>(
      'eq_$deckId',
      (session) => session.setDjDeckEq(deckId: deckId, gainsDb: gainsDb),
    ).then((_) {
      _djDeckEqGains[deckId] = List<double>.unmodifiable(gainsDb);
      notifyListeners();
    });
  }

  Future<void> clearDjDeckEq({required String deckId}) {
    if (deckId != 'A' && deckId != 'B') {
      throw ArgumentError.value(deckId, 'deckId', 'Must be A or B.');
    }
    return _runDjDeckCommand<void>(
      'eq_reset_$deckId',
      (session) => session.clearDjDeckEq(deckId: deckId),
    ).then((_) {
      _djDeckEqGains[deckId] = const [0.0, 0.0, 0.0];
      notifyListeners();
    });
  }

  Future<void> setDjDeckFilter({required String deckId, required int type, required double cutoffHz}) {
    if ((deckId != 'A' && deckId != 'B') ||
        !const [0, 3, 4].contains(type) ||
        !cutoffHz.isFinite || cutoffHz < 40 || cutoffHz > 18000) {
      throw ArgumentError('DJ filter requires deck A/B, bypass/LP/HP and cutoff 40–18000 Hz.');
    }
    return _runDjDeckCommand<void>(
      'filter_$deckId',
      (session) => session.setDjDeckFilter(deckId: deckId, type: type, cutoffHz: cutoffHz),
    ).then((_) {
      _djDeckFilterTypes[deckId] = type;
      _djDeckFilterCutoffs[deckId] = cutoffHz;
      notifyListeners();
    });
  }

  Future<void> setDjDeckLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required String expectedMediaId,
  }) {
    if ((deckId != 'A' && deckId != 'B') ||
        start.isNegative || end <= start ||
        end - start < const Duration(milliseconds: 120) ||
        expectedMediaId.trim().isEmpty) {
      throw ArgumentError('DJ loop requires deck A/B, ordered points at least 120 ms apart and a track identity.');
    }
    return _runDjDeckCommand<void>(
      'loop_$deckId',
      (session) => session.setDjDeckLoopRange(
        deckId: deckId,
        start: start,
        end: end,
        expectedMediaId: expectedMediaId,
      ),
    );
  }

  Future<void> clearDjDeckLoop({required String deckId}) {
    if (deckId != 'A' && deckId != 'B') {
      throw ArgumentError.value(deckId, 'deckId', 'Must be A or B.');
    }
    return _runDjDeckCommand<void>(
      'loop_clear_$deckId',
      (session) => session.clearDjDeckLoop(deckId: deckId),
    );
  }

  /// Retains interactive authority for the complete crossfader drag.
  ///
  /// The retained lease is deliberately separate from ordinary per-command
  /// DJ leases: once user transport preempts this gesture, later slider events
  /// cannot silently reacquire authority after the transport command finishes.
  Future<bool> beginDjCrossfaderGesture() async {
    final session = _media3ProviderSession;
    if (session == null ||
        !_media3ProviderSessionActive ||
        session is! PlaybackDjDeckSession ||
        !_djDualDeckSessionActive) {
      return false;
    }

    final current = _djCrossfaderGestureLease;
    if (current != null) {
      if (current.isCurrent) return true;
      _djCrossfaderGestureLease = null;
    }

    final acquired = await playbackControlArbiter.acquire(
      owner: 'dj_deck_operator',
      priority: PlaybackControlPriority.interactive,
      onRevoked: (revocation) async {
        if (revocation.reason == PlaybackControlRevocationReason.released) {
          return;
        }
        _djCrossfaderGestureLease = null;
        // A dispatched native write cannot be recalled. Drain accepted writes
        // before the higher-priority transport owner is granted.
        while (_djDeckCommandsInFlight.isNotEmpty) {
          await Future.wait(_djDeckCommandsInFlight.toList(growable: false));
        }
      },
    );
    if (acquired == null) return false;
    final lease = acquired;
    if (!lease.isCurrent) return false;
    _djCrossfaderGestureLease = lease;
    return true;
  }

  /// Ends the retained operator gesture. Safe after preemption or disposal.
  Future<void> endDjCrossfaderGesture() async {
    final lease = _djCrossfaderGestureLease;
    _djCrossfaderGestureLease = null;
    // Even a normal gesture end must drain an already-dispatched native write
    // before releasing authority to another controller.
    while (_djDeckCommandsInFlight.isNotEmpty) {
      await Future.wait(_djDeckCommandsInFlight.toList(growable: false));
    }
    if (lease != null) {
      await lease.release();
    }
  }

  /// Crossfader writes are accepted only inside the currently retained drag.
  /// Unlike ordinary deck commands, this path never reacquires a stale lease.
  Future<void> setDjCrossfader(double position) async {
    if (!position.isFinite || position < 0.0 || position > 1.0) {
      throw ArgumentError.value(position, 'position', 'Must be finite and between 0 and 1.');
    }
    final session = _media3ProviderSession;
    final lease = _djCrossfaderGestureLease;
    if (session == null ||
        !_media3ProviderSessionActive ||
        session is! PlaybackDjDeckSession ||
        lease == null ||
        !lease.isCurrent ||
        !lease.authorizeWrite('dj_deck:crossfader')) {
      throw StateError('Crossfader gesture authority is unavailable; no write was sent.');
    }

    final settled = Completer<void>();
    _djDeckCommandsInFlight.add(settled.future);
    try {
      if (!lease.isCurrent) {
        throw StateError('Crossfader gesture was preempted; no write was sent.');
      }
      await (session as PlaybackDjDeckSession).setDjCrossfader(position);
    } finally {
      if (!settled.isCompleted) settled.complete();
      _djDeckCommandsInFlight.remove(settled.future);
    }
  }

  Future<void> setDjDeckChannelGain({
    required String deckId,
    required double gain,
  }) {
    if ((deckId != 'A' && deckId != 'B') ||
        !gain.isFinite || gain < 0.0 || gain > 1.0) {
      throw ArgumentError('DJ channel gain must be finite and between 0 and 1.');
    }
    return _runDjDeckCommand<void>(
      'channel_gain_$deckId',
      (session) => session.setDjDeckChannelGain(deckId: deckId, gain: gain),
    );
  }

  Future<void> previewDjTransition({
    required Uri outgoingUri, required Uri incomingUri,
    required Duration outgoingStart, required Duration incomingStart,
    required Duration duration,
  }) async {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) {
      throw StateError('Start a track once to activate Media3 before auditioning a DJ transition.');
    }
    if (session is! PlaybackTransitionPreviewBackend) {
      throw UnsupportedError('The active playback session does not support isolated DJ preview.');
    }
    await (session as PlaybackTransitionPreviewBackend).playTransitionPreview(
      outgoingUri: outgoingUri, incomingUri: incomingUri,
      outgoingStart: outgoingStart, incomingStart: incomingStart, duration: duration,
    );
  }

  Future<void> stopDjTransitionPreview() async {
    final session = _media3ProviderSession;
    if (session is PlaybackTransitionPreviewBackend) {
      await (session as PlaybackTransitionPreviewBackend).stopTransitionPreview();
    }
  }

  bool _sameManualDjEntry(Song candidate, Song expected) =>
      candidate.id == expected.id &&
      candidate.filePath.trim() == expected.filePath.trim();

  /// Maps the native queue onto Resonate's operator-facing queue by
  /// ordered media identity. Native playback may omit entries that remain in
  /// the provider queue; never infer a native index from an original index.
  /// Returning null means the two queues cannot be reconciled safely.
  Map<int, int>? _manualDjNativeQueueIndices(List<Song> nativeQueue) {
    final indices = <int, int>{};
    var originalCursor = 0;
    for (var nativeIndex = 0;
        nativeIndex < nativeQueue.length;
        nativeIndex++) {
      final nativeSong = nativeQueue[nativeIndex];
      while (originalCursor < _queue.length &&
          !_sameManualDjEntry(_queue[originalCursor], nativeSong)) {
        originalCursor++;
      }
      if (originalCursor >= _queue.length) return null;
      indices[originalCursor] = nativeIndex;
      originalCursor++;
    }
    return indices;
  }

  bool _manualDjPreparedDeckIsCurrent(
    PlaybackEngineSession session,
    ManualDjPreparedDeck prepared,
  ) {
    final currentSong = session.currentSong;
    final nativeQueue = session.queue;
    final nativeIndices = _manualDjNativeQueueIndices(nativeQueue);
    final outgoingNativeIndex = nativeIndices?[prepared.outgoingQueueIndex];
    final incomingNativeIndex = nativeIndices?[prepared.incomingQueueIndex];
    // PreparedDeck stores original Resonate queue occurrences. Resolve both
    // through the current native playlist and require an ordered identity map.
    return _media3ProviderSessionActive &&
        !_disposed &&
        currentSong != null &&
        nativeIndices != null &&
        outgoingNativeIndex != null &&
        incomingNativeIndex != null &&
        outgoingNativeIndex != incomingNativeIndex &&
        _queueStore.index == prepared.outgoingQueueIndex &&
        _sameManualDjEntry(currentSong, prepared.outgoingSong) &&
        session.queueIndex == outgoingNativeIndex &&
        _sameManualDjEntry(
          nativeQueue[outgoingNativeIndex],
          prepared.outgoingSong,
        ) &&
        _sameManualDjEntry(
          _queue[prepared.outgoingQueueIndex],
          prepared.outgoingSong,
        ) &&
        _sameManualDjEntry(
          _queue[prepared.incomingQueueIndex],
          prepared.incomingSong,
        ) &&
        _sameManualDjEntry(
          nativeQueue[incomingNativeIndex],
          prepared.incomingSong,
        );
  }

  Future<void> prepareManualDjDeck({
    required int incomingQueueIndex,
    Duration incomingStartPosition = Duration.zero,
  }) async {
    await cancelPreparedManualDjDeck();
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) {
      throw StateError('Media3 playback must be active before preparing Deck B.');
    }
    if (!session.isPlaying) {
      throw StateError('Resume playback before preparing Deck B.');
    }
    final outgoingSong = session.currentSong;
    final committedQueue = session.queue;
    final nativeIndices = _manualDjNativeQueueIndices(committedQueue);
    final outgoingNativeIndex = session.queueIndex;
    int? outgoingIndex;
    if (nativeIndices != null && outgoingNativeIndex != null) {
      for (final entry in nativeIndices.entries) {
        if (entry.value == outgoingNativeIndex) {
          outgoingIndex = entry.key;
          break;
        }
      }
    }
    if (outgoingSong == null ||
        outgoingNativeIndex == null ||
        outgoingIndex == null ||
        _queueStore.index != outgoingIndex ||
        incomingQueueIndex < 0 ||
        incomingQueueIndex >= _queue.length ||
        incomingQueueIndex == outgoingIndex) {
      throw ArgumentError.value(
        incomingQueueIndex,
        'incomingQueueIndex',
        'Choose a different playable track occurrence from the active queue.',
      );
    }
    final incomingSong = _queue[incomingQueueIndex];
    final incomingNativeIndex = nativeIndices?[incomingQueueIndex];
    if (nativeIndices == null ||
        incomingNativeIndex == null ||
        incomingNativeIndex == outgoingNativeIndex ||
        outgoingNativeIndex < 0 ||
        outgoingNativeIndex >= committedQueue.length ||
        !_sameManualDjEntry(
          committedQueue[outgoingNativeIndex],
          outgoingSong,
        ) ||
        incomingNativeIndex >= committedQueue.length ||
        !_sameManualDjEntry(
          committedQueue[incomingNativeIndex],
          incomingSong,
        )) {
      throw StateError(
        'The DJ queue changed or the selected track is not playable; refresh the workspace before preparing Deck B.',
      );
    }
    if (incomingStartPosition < Duration.zero ||
        (incomingSong.duration > Duration.zero &&
            incomingStartPosition >= incomingSong.duration)) {
      throw ArgumentError.value(
        incomingStartPosition,
        'incomingStartPosition',
        'Cue position must be non-negative and inside the incoming track.',
      );
    }

    final prepared = ManualDjPreparedDeck(
      outgoingSong: outgoingSong,
      incomingSong: incomingSong,
      outgoingQueueIndex: outgoingIndex,
      incomingQueueIndex: incomingQueueIndex,
      cuePosition: incomingStartPosition,
    );
    final lease = await playbackControlArbiter.acquire(
      owner: 'dj_manual_transition',
      priority: PlaybackControlPriority.interactive,
      onRevoked: (revocation) async {
        if (revocation.reason == PlaybackControlRevocationReason.released) return;
        final pendingPreparationSettled =
            _manualDjPreparingLease?.generation == revocation.generation
                ? _manualDjPreparationSettled
                : null;
        final pendingTempoSettled = _manualDjPreparedLease?.generation ==
                revocation.generation
            ? _manualDjParameterWriteSettled
            : null;
        if (pendingPreparationSettled != null) {
          _manualDjPreparationInvalidated = true;
        }
        _manualDjPreparedDeck = null;
        _manualDjPreparedLease = null;
        // A native parameter command is atomic but asynchronous across the
        // MethodChannel. Let it settle before cleanup and before the arbiter
        // grants a higher-priority transport owner.
        if (pendingTempoSettled != null) {
          await pendingTempoSettled.future;
        }
        // Invalidate the standby immediately, then wait for any dispatched
        // preload to settle before the arbiter grants the higher-priority
        // controller. A second cleanup fences a late native prepare result.
        Future<void> retireStandby() async {
          try { await session.cancelCrossfade(); } catch (_) {}
          try { await session.clearDeckEqOverlay(deck: 'standby'); } catch (_) {}
          try {
            await _resetManualDeckParametersToUnity(session);
          } catch (_) {}
        }
        await retireStandby();
        if (pendingPreparationSettled != null) {
          await pendingPreparationSettled.future;
          await retireStandby();
        }
        notifyListeners();
      },
    );
    if (lease == null) {
      throw StateError('DJ playback authority is busy; Deck B was not changed.');
    }

    final preparationDone = Completer<void>();
    final preparationSettled = Completer<void>();
    _manualDjPreparingDeck = prepared;
    _manualDjPreparingLease = lease;
    _manualDjPreparationDone = preparationDone;
    _manualDjPreparationSettled = preparationSettled;
    _manualDjPreparationInvalidated = false;

    try {
      if (!lease.authorizeWrite('dj_manual_preload')) {
        throw StateError('Manual DJ lease expired before deck preparation.');
      }
      try {
        await session.preloadNext(
          incomingSong,
          queueIndex: incomingNativeIndex,
          startPosition: incomingStartPosition,
        );
      } finally {
        if (!preparationSettled.isCompleted) preparationSettled.complete();
      }
      if (_manualDjPreparationInvalidated ||
          !identical(_manualDjPreparingLease, lease) ||
          !lease.isCurrent ||
          !_manualDjPreparedDeckIsCurrent(session, prepared)) {
        throw StateError('Manual DJ preparation was superseded.');
      }
      if (session.crossfadeStatus != 'ready') {
        throw StateError('Media3 standby deck did not reach its ready state.');
      }
      // The newly prepared standby may be the outgoing physical player
      // from a previous handoff. Normalize only that muted deck, preserving
      // the current on-air deck's native speed and pitch.
      await _resetManualStandbyTempo(session);
      if (!lease.isCurrent ||
          !_manualDjPreparedDeckIsCurrent(session, prepared)) {
        throw StateError('Manual DJ preparation lost authority during tempo normalization.');
      }
      // Keep the interactive lease while the operator reviews Deck B. This
      // prevents automatic DJ work from replacing the standby occurrence.
      // User transport remains able to preempt this lease.
      _manualDjPreparingDeck = null;
      _manualDjPreparingLease = null;
      _manualDjPreparationDone = null;
      _manualDjPreparationSettled = null;
      _manualDjPreparationInvalidated = false;
      _manualDjPreparedDeck = prepared;
      _manualDjPreparedLease = lease;
      preparationDone.complete();
      await ResonateDiagnostics.recordDj(
        stage: 'manual_deck_prepare',
        outcome: 'ready',
        reason: 'operator_requested',
        songId: incomingSong.id,
        extra: {
          'outgoingSongId': outgoingSong.id,
          'incomingQueueIndex': incomingQueueIndex,
          'incomingNativeQueueIndex': incomingNativeIndex,
          'cuePositionMs': incomingStartPosition.inMilliseconds,
          'leaseHeldForReview': true,
        },
      );

      notifyListeners();
      unawaited(VoiceCueService.instance.speakForEvent(
        eventType: 'incoming_track_prepared',
        origin: VoiceCueOrigin.djManual,
        eventId: 'manual_standby_ready_${incomingSong.id}_${incomingQueueIndex}_${DateTime.now().microsecondsSinceEpoch}',
        semanticGroup: 'incoming_preparation',
        fallbackCueId: 'deck_console_workspace.console_standby_ready',
        confirmed: true,
      ));
    } catch (error) {
      _manualDjPreparedDeck = null;
      _manualDjPreparedLease = null;
      if (identical(_manualDjPreparingLease, lease)) {
        _manualDjPreparingDeck = null;
        _manualDjPreparingLease = null;
        _manualDjPreparationDone = null;
        _manualDjPreparationSettled = null;
        _manualDjPreparationInvalidated = false;
      }
      if (!preparationSettled.isCompleted) preparationSettled.complete();
      if (lease.isCurrent) {
        try { await session.cancelCrossfade(); } catch (_) {}
        try { await session.clearDeckEqOverlay(deck: 'standby'); } catch (_) {}
        try {
          await _resetManualStandbyTempo(session);
        } catch (_) {}
      }
      await lease.release();
      if (!preparationDone.isCompleted) preparationDone.complete();
      await ResonateDiagnostics.recordDj(
        stage: 'manual_deck_prepare',
        outcome: 'failed',
        reason: error.toString(),
        songId: incomingSong.id,
        extra: {'incomingQueueIndex': incomingQueueIndex},
      );
      rethrow;
    }
  }

  /// Releases a prepared standby deck and its retained interactive lease.
  /// Safe after revocation, promotion, or repeated cancellation.
  Future<void> cancelPreparedManualDjDeck() async {
    final preparingLease = _manualDjPreparingLease;
    final preparationDone = _manualDjPreparationDone;
    final session = _media3ProviderSession;
    if (preparingLease != null && preparationDone != null) {
      _manualDjPreparationInvalidated = true;
      if (preparingLease.isCurrent && session != null) {
        try { await session.cancelCrossfade(); } catch (_) {}
        try { await session.clearDeckEqOverlay(deck: 'standby'); } catch (_) {}
        try {
          await _resetManualStandbyTempo(session);
        } catch (_) {}
      }
      // Keep the lease until the in-flight preload acknowledges completion.
      // Its owner then performs the final cleanup and releases authority.
      await preparationDone.future;
      return;
    }

    final lease = _manualDjPreparedLease;
    final pendingTempoWrite = _manualDjParameterWriteSettled;
    if (pendingTempoWrite != null) {
      await pendingTempoWrite.future;
    }
    if (lease == null || !identical(_manualDjPreparedLease, lease)) return;
    _manualDjPreparedDeck = null;
    _manualDjPreparedLease = null;
    if (lease.isCurrent && session != null) {
      try { await session.cancelCrossfade(); } catch (_) {}
      try { await session.clearDeckEqOverlay(deck: 'standby'); } catch (_) {}
      try {
        await _resetManualStandbyTempo(session);
      } catch (_) {}
    }
    await lease.release();
    if (!_disposed) notifyListeners();
  }

  /// A higher-priority user transport takes the Console tempo state out
  /// of scope. Restore both logical decks to neutral after the transition has
  /// been cancelled so standard playback never inherits a DJ tempo setting.
  Future<void> _resetManualDeckParametersToUnity(
    PlaybackEngineSession session,
  ) async {
    if (session is PlaybackDeckParametersSession) {
      await (session as PlaybackDeckParametersSession)
          .setDeckPlaybackParameters(
        activeSpeed: 1.0,
        activePitch: 1.0,
        standbySpeed: 1.0,
        standbyPitch: 1.0,
      );
    } else {
      await session.setDeckPlaybackSpeeds(
        activeSpeed: 1.0,
        standbySpeed: 1.0,
      );
    }
  }

  /// Restore only the muted standby deck to unity while preserving the
  /// active physical deck's authoritative speed and pitch. If native readback
  /// is incomplete, fail closed and leave the muted deck untouched.
  Future<void> _resetManualStandbyTempo(PlaybackEngineSession session) async {
    if (session is! PlaybackDeckParametersSession) return;
    final state = _media3ShadowState;
    final activeSpeed = state?.activeDeckSpeed;
    final activePitch = state?.activeDeckPitch;
    if (activeSpeed == null ||
        activePitch == null ||
        !activeSpeed.isFinite ||
        !activePitch.isFinite ||
        activeSpeed < 0.5 ||
        activeSpeed > 2.0 ||
        activePitch < 0.5 ||
        activePitch > 2.0) {
      return;
    }
    await (session as PlaybackDeckParametersSession)
        .setDeckPlaybackParameters(
      activeSpeed: activeSpeed,
      activePitch: activePitch,
      standbySpeed: 1.0,
      standbyPitch: 1.0,
    );
  }

  /// Applies atomic active/standby speed and pitch only while the operator
  /// still owns the prepared-deck lease. The UI must never call the session
  /// capability directly; this is the single-writer gate for manual tempo.
  ///
  /// Logical active/standby factors are applied to the verified native player
  /// roles. The method deliberately refuses transitions and stale queue maps.
  Future<void> setPreparedManualDjDeckParameters({
    required String physicalDeckId,
    required double speed,
    required double pitch,
  }) async {
    if (_manualDjParameterWriteInFlight) {
      throw StateError('A tempo update is already being applied; wait for native confirmation.');
    }
    if ((physicalDeckId != 'A' && physicalDeckId != 'B') ||
        !speed.isFinite ||
        !pitch.isFinite ||
        speed < 0.94 ||
        speed > 1.06 ||
        pitch < 0.94 ||
        pitch > 1.06) {
      throw ArgumentError('Manual tempo must remain within the Console ±6% policy.');
    }
    final session = _media3ProviderSession;
    final prepared = _manualDjPreparedDeck;
    final lease = _manualDjPreparedLease;
    final state = _media3ShadowState;
    if (session == null ||
        session is! PlaybackDeckParametersSession ||
        !_media3ProviderSessionActive ||
        prepared == null ||
        lease == null ||
        !lease.isCurrent ||
        !_manualDjPreparedDeckIsCurrent(session, prepared) ||
        !session.isPlaying ||
        session.crossfadeStatus != 'ready' ||
        _crossfadeInProgress ||
        _automaticCrossfadeInFlight ||
        state == null ||
        (state.activeDeckId != 'A' && state.activeDeckId != 'B')) {
      throw StateError(
        'Manual tempo is unavailable until Deck B is prepared and playback is idle between transitions.',
      );
    }
    final activeSpeed = state.activeDeckSpeed;
    final activePitch = state.activeDeckPitch;
    final standbySpeed = state.standbyDeckSpeed;
    final standbyPitch = state.standbyDeckPitch;
    if (activeSpeed == null ||
        activePitch == null ||
        standbySpeed == null ||
        standbyPitch == null ||
        [activeSpeed, activePitch, standbySpeed, standbyPitch].any(
          (value) => !value.isFinite || value < 0.5 || value > 2.0,
        )) {
      throw StateError('Native deck speed/pitch readback is incomplete.');
    }
    final updateActive = physicalDeckId == state.activeDeckId;
    final nextActiveSpeed = updateActive ? speed : activeSpeed;
    final nextActivePitch = updateActive ? pitch : activePitch;
    final nextStandbySpeed = updateActive ? standbySpeed : speed;
    final nextStandbyPitch = updateActive ? standbyPitch : pitch;
    if (!lease.authorizeWrite('dj_manual_deck_playback_parameters')) {
      throw StateError('Manual DJ lease expired before tempo update.');
    }

    _manualDjParameterWriteInFlight = true;
    final settled = Completer<void>();
    _manualDjParameterWriteSettled = settled;
    try {
      await (session as PlaybackDeckParametersSession)
          .setDeckPlaybackParameters(
        activeSpeed: nextActiveSpeed,
        activePitch: nextActivePitch,
        standbySpeed: nextStandbySpeed,
        standbyPitch: nextStandbyPitch,
      );
      // Force a fresh native snapshot before another physical deck can build
      // a complete command from stale role values.
      if (session is PlaybackStateRefreshSession) {
        await (session as PlaybackStateRefreshSession).refreshState();
      }
      if (!lease.isCurrent ||
          !identical(_manualDjPreparedLease, lease) ||
          !identical(_manualDjPreparedDeck, prepared) ||
          !_manualDjPreparedDeckIsCurrent(session, prepared)) {
        throw StateError('Manual tempo update was superseded by playback authority or queue change.');
      }
      await ResonateDiagnostics.recordDj(
        stage: 'manual_deck_parameters',
        outcome: 'applied',
        reason: 'operator_requested',
        songId: prepared.incomingSong.id,
        extra: {
          'physicalDeckId': physicalDeckId,
          'outgoingQueueIndex': prepared.outgoingQueueIndex,
          'incomingQueueIndex': prepared.incomingQueueIndex,
          'activeSpeed': nextActiveSpeed,
          'activePitch': nextActivePitch,
          'standbySpeed': nextStandbySpeed,
          'standbyPitch': nextStandbyPitch,
        },
      );
    } finally {
      _manualDjParameterWriteInFlight = false;
      if (!settled.isCompleted) settled.complete();
      if (identical(_manualDjParameterWriteSettled, settled)) {
        _manualDjParameterWriteSettled = null;
      }
    }
  }

  Future<void> cuePreparedManualDjDeck(Duration position) async {
    if (_manualDjParameterWriteInFlight) {
      throw StateError('Wait for the tempo update to settle before cueing Deck B.');
    }
    if (position < Duration.zero) {
      throw ArgumentError.value(position, 'position', 'Must not be negative.');
    }
    final session = _media3ProviderSession;
    final prepared = _manualDjPreparedDeck;
    final lease = _manualDjPreparedLease;
    if (session == null ||
        session is! PlaybackStandbyCueBackend ||
        prepared == null ||
        lease == null ||
        !lease.isCurrent ||
        !_manualDjPreparedDeckIsCurrent(session, prepared)) {
      await cancelPreparedManualDjDeck();
      throw StateError('Prepare Deck B again before changing its cue point.');
    }
    if (prepared.incomingSong.duration > Duration.zero &&
        position >= prepared.incomingSong.duration) {
      throw ArgumentError.value(
        position,
        'position',
        'Cue position must be inside the incoming track.',
      );
    }
    if (!lease.authorizeWrite('dj_manual_standby_cue') ||
        session.crossfadeStatus != 'ready') {
      await cancelPreparedManualDjDeck();
      throw StateError('Prepared Deck B is no longer available for cueing.');
    }
    final incomingNativeIndex =
        _manualDjNativeQueueIndices(session.queue)?[prepared.incomingQueueIndex];
    if (incomingNativeIndex == null) {
      await cancelPreparedManualDjDeck();
      throw StateError('The selected Deck B track is no longer in the native queue.');
    }
    await (session as PlaybackStandbyCueBackend).seekStandby(
      position: position,
      expectedMediaId: prepared.incomingSong.id,
      expectedQueueIndex: incomingNativeIndex,
    );
    if (!lease.isCurrent ||
        !_manualDjPreparedDeckIsCurrent(session, prepared)) {
      throw StateError('Deck B cue operation was superseded.');
    }
    _manualDjPreparedDeck = prepared.withCue(position);
    await ResonateDiagnostics.recordDj(
      stage: 'manual_deck_cue',
      outcome: 'applied',
      reason: 'operator_requested',
      songId: prepared.incomingSong.id,
      extra: {
        'incomingQueueIndex': prepared.incomingQueueIndex,
        'cuePositionMs': position.inMilliseconds,
      },
    );
    notifyListeners();
  }

  Future<void> crossfadePreparedManualDjDeck({
    required Duration duration,
  }) async {
    if (_manualDjParameterWriteInFlight) {
      throw StateError('Wait for the tempo update to settle before performing the handoff.');
    }
    if (duration < const Duration(milliseconds: 250) ||
        duration > const Duration(seconds: 15)) {
      throw ArgumentError.value(duration, 'duration', 'Must be 250 ms–15 s.');
    }
    final session = _media3ProviderSession;
    final prepared = _manualDjPreparedDeck;
    final lease = _manualDjPreparedLease;
    if (session == null ||
        prepared == null ||
        lease == null ||
        !lease.isCurrent ||
        !_manualDjPreparedDeckIsCurrent(session, prepared) ||
        !session.isPlaying ||
        session.crossfadeStatus != 'ready') {
      await cancelPreparedManualDjDeck();
      throw StateError('Prepare Deck B again before starting the crossfade.');
    }
    final incomingNativeIndex =
        _manualDjNativeQueueIndices(session.queue)?[prepared.incomingQueueIndex];
    if (incomingNativeIndex == null) {
      await cancelPreparedManualDjDeck();
      throw StateError('The selected Deck B track is no longer in the native queue.');
    }
    try {
      if (!lease.authorizeWrite('dj_manual_crossfade') ||
          !_manualDjPreparedDeckIsCurrent(session, prepared)) {
        throw StateError('Manual DJ lease expired before crossfade start.');
      }
      await session.crossfade(duration: duration);

      final timeout = Stopwatch()..start();
      while (session.currentSong == null ||
          !_sameManualDjEntry(session.currentSong!, prepared.incomingSong) ||
          session.queueIndex != incomingNativeIndex) {
        if (!lease.isCurrent) {
          throw StateError('Manual DJ transition was preempted by another playback controller.');
        }
        if (!_media3ProviderSessionActive || _disposed) {
          throw StateError('Media3 session ended during the manual DJ transition.');
        }
        if (!session.isPlaying && session.crossfadeStatus != 'paused') {
          throw StateError('Playback stopped before the manual DJ transition completed.');
        }
        if (session.crossfadeStatus == 'incoming_error' ||
            session.crossfadeStatus == 'cancelled') {
          throw StateError('Media3 could not complete the requested manual transition.');
        }
        if (timeout.elapsed > duration + const Duration(seconds: 8)) {
          throw TimeoutException('Media3 did not promote the prepared DJ deck.');
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      if (!lease.isCurrent) {
        throw StateError('Manual DJ transition lost playback authority at promotion.');
      }
      // PlaybackParameters remain attached to their physical ExoPlayer.
      // Do not normalize here: the incoming deck's tempo must survive promotion.
      if (!lease.isCurrent) {
        throw StateError('Manual DJ transition was preempted at promotion.');
      }
      _manualDjPreparedDeck = null;
      _manualDjPreparedLease = null;
      _preloadedNextSongId = null;
      _media3DjTransitionPreparation = null;
      _crossfadeInProgress = false;
      _automaticCrossfadeInFlight = false;
      _transitionArmedAt = null;
      _reconcileMedia3ProviderSession();
      await _refreshTrackLevelingFor(prepared.incomingSong);
      if (!lease.isCurrent) return;

      notifyListeners();
      await ResonateDiagnostics.recordDj(
        stage: 'manual_transition',
        outcome: 'committed',
        reason: 'operator_requested',
        songId: prepared.incomingSong.id,
        extra: {
          'outgoingSongId': prepared.outgoingSong.id,
          'incomingQueueIndex': prepared.incomingQueueIndex,
          'incomingStartPositionMs': prepared.cuePosition.inMilliseconds,
          'durationMs': duration.inMilliseconds,
        },
      );
    } catch (error) {
      if (lease.isCurrent) {
        try { await session.cancelCrossfade(); } catch (_) {}
        if (lease.isCurrent) {
          try { await session.clearDeckEqOverlay(deck: 'standby'); } catch (_) {}
        }
        if (lease.isCurrent) {
          try {
            await _resetManualStandbyTempo(session);
          } catch (_) {}
        }
      }
      _manualDjPreparedDeck = null;
      _manualDjPreparedLease = null;
      await ResonateDiagnostics.recordDj(
        stage: 'manual_transition',
        outcome: 'failed',
        reason: error.toString(),
        songId: prepared.incomingSong.id,
        extra: {
          'outgoingSongId': prepared.outgoingSong.id,
          'incomingQueueIndex': prepared.incomingQueueIndex,
          'incomingStartPositionMs': prepared.cuePosition.inMilliseconds,
        },
      );
      rethrow;
    } finally {
      await lease.release();
    }
  }

  /// Backwards-compatible one-shot entry point. The workspace uses the
  /// explicit prepare/cue/crossfade operations above.
  Future<void> performManualDjTransition({
    required int incomingQueueIndex,
    required Duration duration,
    Duration incomingStartPosition = Duration.zero,
  }) async {
    await prepareManualDjDeck(
      incomingQueueIndex: incomingQueueIndex,
      incomingStartPosition: incomingStartPosition,
    );
    await crossfadePreparedManualDjDeck(duration: duration);
  }

  /// Step 2–3: optional beat seek + tempo stretch for the incoming handoff.
  Future<void> _prepareDjHandoff({
    required AudioPlayer outgoing,
    required AudioPlayer incoming,
    required Song? outgoingSong,
    required Song incomingSong,
  }) async {
    _lastDjCrossfadeBiasMs = 0;
    _activeDjExecutionPlan = null;
    if ((!_djHandoffsLive) || _djAnalysis == null) {
      return;
    }
    if (outgoingSong == null) return;
    try {
      final loadedProfiles = await Future.wait<DjTrackProfile?>([
        _djAnalysis!.getProfile(outgoingSong.id),
        _djAnalysis!.getProfile(incomingSong.id),
      ]);
      final rawProfileA = loadedProfiles[0];
      final rawProfileB = loadedProfiles[1];
      final pairPreset = await DjTransitionPresetStore.get(outgoingSong.id, incomingSong.id);
      final presetUsable = pairPreset?.isUsableFor(
        outgoingPositionMs: _legacyTransport.position(outgoing).inMilliseconds,
        outgoingDurationMs: rawProfileA?.durationMs ?? (outgoingSong.duration.inMilliseconds > 0 ? outgoingSong.duration.inMilliseconds : null),
        incomingDurationMs: rawProfileB?.durationMs ?? (incomingSong.duration.inMilliseconds > 0 ? incomingSong.duration.inMilliseconds : null),
      ) ?? false;
      final profileA = rawProfileA != null && presetUsable ? pairPreset!.applyOutgoing(rawProfileA) : rawProfileA;
      final profileB = rawProfileB != null && presetUsable ? pairPreset!.applyIncoming(rawProfileB) : rawProfileB;
      if (profileA != null && profileB != null) {
        // Autonomous layer: the musical brain proposes valid candidates;
        // local learning softly reranks them without ever removing fallback.
        final learnedCandidate = await _djAutopilotPlanner.choose(
          outgoing: profileA,
          incoming: profileB,
          outgoingPositionMs: _legacyTransport.position(outgoing).inMilliseconds,
          preferredDurationMs: presetUsable ? pairPreset!.durationMs : _crossfadeDurationMs,
          maxDurationMs: 1 << 30,
          policy: _djPolicy,
          preferredKind: presetUsable ? pairPreset?.preferredKind : null,
        );
        final v2 = _djEngine.execution.plan(
          outgoing: profileA,
          incoming: profileB,
          candidate: learnedCandidate,
          policy: _djPolicy,
        );
        if (!v2.fallback) {
          await _applyV2DjHandoff(
            outgoing: outgoing,
            incoming: incoming,
            outgoingSong: outgoingSong,
            incomingSong: incomingSong,
            profileA: profileA,
            profileB: profileB,
            plan: v2,
          );
          _activeDjExecutionPlan = v2;
          return;
        }
        await ResonateDiagnostics.recordDj(stage: 'v2_brain', outcome: 'fallback', reason: v2.reason, songId: incomingSong.id, extra: {'kind': v2.candidate.kind.name, 'score': v2.candidate.score});
      }

      List<DjAnalysis> results;
      try {
        final aFuture = _djAnalysis!.analyzeSongCachedFirst(outgoingSong);
        final bFuture = _djAnalysis!.analyzeSongCachedFirst(incomingSong);
        results = await Future.wait<DjAnalysis>([aFuture, bFuture]).timeout(
          const Duration(milliseconds: 2200),
          onTimeout: () => const <DjAnalysis>[],
        );
      } catch (e) {
        await ResonateDiagnostics.recordDj(
          stage: 'handoff_prepare',
          outcome: 'failed',
          reason: 'analysis_wait: $e',
        );
        return;
      }
      if (results.length < 2) return;
      final analysisA = results[0];
      final analysisB = results[1];
      final outPos = _legacyTransport.position(outgoing).inMilliseconds;
      final outDur = outgoingSong.duration.inMilliseconds > 0
          ? outgoingSong.duration.inMilliseconds
          : analysisA.durationMs;
      final plan = await planDjTransitionLearned(
        analysisA: analysisA,
        analysisB: analysisB,
        tempoMatchActive: _djTempoMatchActive,
        beatAlignActive: _djBeatAlignActive,
        maxStretchPercent: _djMaxStretchPercent,
        fromSongId: outgoingSong.id,
        toSongId: incomingSong.id,
        outgoingPositionMs: outPos,
        outgoingDurationMs: outDur,
      );
      _lastDjCrossfadeBiasMs = plan.crossfadeBiasMs;
      _lastDjEnergyScore = plan.energyScore.isFinite
          ? plan.energyScore.clamp(0.0, 1.0).toDouble()
          : 0.5;

      if (plan.strategy == 'safe_fallback') {
        await ResonateDiagnostics.record('dj_handoff_safe_fallback', {
          'reason': plan.reason,
          'strategy': plan.strategy,
          'outgoingSongId': outgoingSong.id,
          'incomingSongId': incomingSong.id,
          ...plan.toDiagExtra(),
        });
        await ResonateDiagnostics.recordDj(
          stage: 'handoff',
          outcome: 'applied',
          reason: plan.reason,
          songId: incomingSong.id,
          extra: plan.toDiagExtra(),
        );
        return;
      }

      final bpmA = plan.bpmA;
      final bpmB = plan.bpmB;
      if (bpmA == null || bpmB == null || bpmA < 40 || bpmB < 40) {
        await ResonateDiagnostics.recordDj(
          stage: 'handoff',
          outcome: 'applied',
          reason: 'missing_bpm_after_plan',
          songId: incomingSong.id,
          extra: plan.toDiagExtra(),
        );
        return;
      }
      final stretch = plan.stretch;
      final effectiveBpmB = stretch?.effectiveBpm ?? bpmB;
      final beatOffsetB = analysisB.beatOffsetMs ?? 0;
      final beatOffsetA = analysisA.beatOffsetMs ?? 0;
      var beatApplied = false;
      var tempoApplied = false;

      if (plan.attemptBeatAlign) {
        final posMs = _legacyTransport.position(outgoing).inMilliseconds;
        final seek = plan.usePhraseGrid
            ? computePhraseAlignedSeekMs(
                bpmA: stretch != null ? stretch.effectiveBpm : bpmA,
                beatOffsetMsA: beatOffsetA,
                bpmB: effectiveBpmB,
                beatOffsetMsB: beatOffsetB,
                outgoingPositionMs: posMs,
                beatsPerPhrase: plan.phraseBeats,
                maxRelativeDelta: stretch != null ? 0.22 : 0.09,
              )
            : computeBeatAlignedSeekMs(
                bpmA: stretch != null ? stretch.effectiveBpm : bpmA,
                beatOffsetMsA: beatOffsetA,
                bpmB: effectiveBpmB,
                beatOffsetMsB: beatOffsetB,
                outgoingPositionMs: posMs,
                maxRelativeDelta: stretch != null ? 0.22 : 0.09,
              );
        if (seek == null) {
          await ResonateDiagnostics.recordDj(
            stage: 'beat_align',
            outcome: 'skipped',
            reason: 'bpm_delta',
            bpmA: bpmA,
            bpmB: bpmB,
            songId: incomingSong.id,
          );
        } else {
          final dur = _legacyTransport.duration(incoming) ?? incomingSong.duration;
          var target = seek;
          if (dur > Duration.zero && target >= dur) {
            final periodMs = (60000.0 / effectiveBpmB).round();
            if (periodMs > 0) {
              target = Duration(milliseconds: target.inMilliseconds % periodMs);
            } else {
              target = Duration.zero;
            }
          }
          await _seekLegacyPlayer(incoming, target);
          beatApplied = true;
          await ResonateDiagnostics.record('dj_beat_align_applied', {
            'outgoingSongId': outgoingSong.id,
            'incomingSongId': incomingSong.id,
            'bpmA': bpmA,
            'bpmB': bpmB,
            'seekMs': target.inMilliseconds,
            'outgoingPosMs': posMs,
            'stretched': stretch != null,
            'harmonicScore': plan.harmonicScore,
          });
        }
      }

      if (stretch != null) {
        try {
          if ((stretch.speedOutgoing - 1.0).abs() > 0.001) {
            await _setLegacySpeed(outgoing, stretch.speedOutgoing);
          }
          await _setLegacySpeed(incoming, stretch.speedIncoming);
          _djStretchSpeedOut = stretch.speedOutgoing;
          _djStretchSpeedIn = stretch.speedIncoming;
          tempoApplied = true;
          await ResonateDiagnostics.record('dj_tempo_match_applied', {
            'outgoingSongId': outgoingSong.id,
            'incomingSongId': incomingSong.id,
            'bpmA': bpmA,
            'bpmB': bpmB,
            'speedOut': stretch.speedOutgoing,
            'speedIn': stretch.speedIncoming,
            'mode': stretch.mode,
            'effectiveBpm': stretch.effectiveBpm,
            'harmonicScore': plan.harmonicScore,
          });
        } catch (e) {
          await _clearDjStretchSpeeds(outgoing: outgoing, incoming: incoming);
          await ResonateDiagnostics.recordDj(
            stage: 'tempo_match',
            outcome: 'failed',
            reason: e.toString(),
            songId: incomingSong.id,
          );
        }
      }

      final appliedStrategy = tempoApplied && beatApplied
          ? 'beat_tempo'
          : (tempoApplied
              ? 'tempo_match'
              : (beatApplied ? 'beat_align' : 'safe_fallback'));
      await ResonateDiagnostics.recordDj(
        stage: 'handoff',
        outcome: 'applied',
        reason: appliedStrategy,
        songId: incomingSong.id,
        bpmA: bpmA,
        bpmB: bpmB,
        extra: {
          ...plan.toDiagExtra(),
          'strategyApplied': appliedStrategy,
          'beatApplied': beatApplied,
          'tempoApplied': tempoApplied,
        },
      );
      _lastDjHandoffAt = DateTime.now();
      _lastDjFromId = outgoingSong.id;
      _lastDjToId = incomingSong.id;
      _lastDjStrategy = appliedStrategy;
      _lastDjTransitionScore = null;
      _lastDjTransitionConfidence = math.min(plan.confidenceA, plan.confidenceB);
      _lastDjTransitionRisks = const <String>[];
      _lastDjTransitionDurationMs = null;
      _lastDjRecoveryAttempts = 0;
      notifyListeners(); // dj transition chip
    } catch (e) {
      debugPrint('DJ handoff prepare skipped: $e');
      try {
        await ResonateDiagnostics.recordDj(
          stage: 'handoff_prepare',
          outcome: 'failed',
          reason: e.toString(),
        );
      } catch (_) {}
    }
  }

  Future<void> _applyV2DjHandoff({
    required AudioPlayer outgoing,
    required AudioPlayer incoming,
    required Song outgoingSong,
    required Song incomingSong,
    required DjTrackProfile profileA,
    required DjTrackProfile profileB,
    required DjExecutionPlan plan,
  }) async {
    final candidate = plan.candidate;
    _lastDjCrossfadeBiasMs = 0;
    _lastDjEnergyScore = candidate.scores['energy'] ?? 0.5;
    _lastDjBassDuckNeeded = candidate.risks.contains(DjRiskType.bassCollision);

    // The V2 execution planner is now the source of truth for transition
    // timing. The existing A/B crossfade loop remains the actual audio executor.
    // This deliberately keeps execution engine-neutral: if a step is unknown,
    // ordinary crossfade behavior remains the safe fallback.
    for (final step in plan.steps) {
      if (step.action == 'extend_crossfade') {
        final requested = (step.parameters['durationMs'] as num?)?.toInt();
        if (requested != null) {
          _lastDjCrossfadeBiasMs =
              (requested - candidate.durationMs).clamp(-4000, 8000).toInt();
        }
      }
    }

    final incomingDuration = _legacyTransport.duration(incoming) ?? incomingSong.duration;
    final seekMs = candidate.incomingStartMs
        .clamp(0, incomingDuration.inMilliseconds)
        .toInt();
    await _seekLegacyPlayer(incoming, Duration(milliseconds: seekMs));

    await ResonateDiagnostics.recordDj(
      stage: 'v2_execution',
      outcome: 'prepared',
      reason: 'timeline_mapped_to_ab',
      songId: incomingSong.id,
      extra: {
        'kind': candidate.kind.name,
        'incomingStartMs': seekMs,
        'durationMs': candidate.durationMs,
        'crossfadeBiasMs': _lastDjCrossfadeBiasMs,
        'steps': plan.steps.map((step) => {
          'action': step.action,
          'atMs': step.atMs,
          'parameters': step.parameters,
        }).toList(),
      },
    );

    var tempoApplied = false;
    _lastDjIncomingBeatMs = profileB.beatGrid.beatMs;
    _lastDjIncomingBpm = profileB.beatGrid.bpm;
    _djBeatCorrectionAttempts = 0;
    if (_djTempoMatchActive &&
        profileA.beatGrid.bpm != null &&
        profileB.beatGrid.bpm != null) {
      final stretch = _safeProfileTempoStretch(
        profileA,
        profileB,
        candidate: plan.candidate,
        maxStretchPercent: _djMaxStretchPercent,
      );
      if (stretch != null) {
        await _setLegacySpeed(outgoing, stretch.speedOutgoing);
        await _setLegacySpeed(incoming, stretch.speedIncoming);
        _djStretchSpeedOut = stretch.speedOutgoing;
        _djStretchSpeedIn = stretch.speedIncoming;
        tempoApplied = true;
      }
    }

    _lastDjHandoffAt = DateTime.now();
    _lastDjFromId = outgoingSong.id;
    _lastDjToId = incomingSong.id;
    _lastDjStrategy = candidate.kind.name;
    _lastDjTransitionScore = candidate.score;
    _lastDjTransitionConfidence = candidate.confidence;
    _lastDjTransitionRisks = candidate.risks.map((r) => r.name).toList();
    _lastDjTransitionDurationMs = candidate.durationMs;
    _lastDjRecoveryAttempts = 0;
    notifyListeners(); // dj transition chip
    await ResonateDiagnostics.recordDj(
      stage: 'v2_handoff',
      outcome: 'applied',
      reason: plan.reason,
      songId: incomingSong.id,
      extra: {
        'kind': candidate.kind.name,
        'score': candidate.score,
        'confidence': candidate.confidence,
        'seekMs': seekMs,
        'tempoApplied': tempoApplied,
        'risks': candidate.risks.map((r) => r.name).toList(),
        'scores': candidate.scores,
      },
    );
  }

  /// Builds a player-agnostic DJ handoff for the injected Media3 session.
  /// The incoming phrase offset and independent deck rates are applied during
  /// standby preload, before the native equal-power crossfade is armed.
  Future<Media3DjTransitionPreparation> _prepareMedia3DjHandoff({
    required Song outgoingSong,
    required Song incomingSong,
    required int outgoingPositionMs,
  }) async {
    _lastDjCrossfadeBiasMs = 0;
    _activeDjExecutionPlan = null;
    _lastDjIncomingBeatMs = const <int>[];
    _lastDjIncomingBpm = null;
    // Consume through the canonical key builder used by the approval handoff.
    // A review-time fallback must remain a fallback; never promote it into a
    // DJ execution plan merely because a later lookup happens to succeed.
    final approved = takeApprovedDjTransition(
      outgoingSong.id,
      incomingSong.id,
    );
    if (approved?.fallback == true) {
      await ResonateDiagnostics.recordDj(
        stage: 'media3_approved_plan',
        outcome: 'approved_fallback',
        reason: approved!.reason,
        songId: incomingSong.id,
        extra: {'fromSongId': outgoingSong.id},
      );
      return const Media3DjTransitionPreparation();
    }
    if ((!_djHandoffsLive && approved == null) ||
        !_modeCrossfadeAllowed ||
        _djAnalysis == null) {
      if (approved != null) {
        await ResonateDiagnostics.recordDj(
          stage: 'media3_approved_plan',
          outcome: 'rejected_runtime_unavailable',
          reason: !_modeCrossfadeAllowed
              ? 'mode_crossfade_restricted'
              : 'analysis_service_unavailable',
          songId: incomingSong.id,
          extra: {'fromSongId': outgoingSong.id},
        );
      }
      return const Media3DjTransitionPreparation();
    }

    try {
      final profiles = await Future.wait<DjTrackProfile?>([
        _djAnalysis!.getProfile(outgoingSong.id),
        _djAnalysis!.getProfile(incomingSong.id),
      ]);
      final rawProfileA = profiles[0];
      final rawProfileB = profiles[1];
      final pairPreset = await DjTransitionPresetStore.get(outgoingSong.id, incomingSong.id);
      final presetUsable = pairPreset?.isUsableFor(
        outgoingPositionMs: outgoingPositionMs,
        outgoingDurationMs: rawProfileA?.durationMs ?? (outgoingSong.duration.inMilliseconds > 0 ? outgoingSong.duration.inMilliseconds : null),
        incomingDurationMs: rawProfileB?.durationMs ?? (incomingSong.duration.inMilliseconds > 0 ? incomingSong.duration.inMilliseconds : null),
      ) ?? false;
      final profileA = rawProfileA != null && presetUsable ? pairPreset!.applyOutgoing(rawProfileA) : rawProfileA;
      final profileB = rawProfileB != null && presetUsable ? pairPreset!.applyIncoming(rawProfileB) : rawProfileB;
      if (profileA != null && profileB != null) {
        // Prefer the exact candidate the user reviewed and approved. The
        // execution planner revalidates it against the real outgoing position
        // and current deck durations before any seek or speed change.
        // A review can happen well before playback reaches this pair. Never
        // execute a reviewed cue that has already fallen behind the playhead.
        final approvedCueIsAhead = approved != null &&
            approved.candidate.outgoingStartMs >= outgoingPositionMs;
        final candidate = approvedCueIsAhead
            ? approved.candidate
            : await _djAutopilotPlanner.choose(
                outgoing: profileA,
                incoming: profileB,
                outgoingPositionMs: outgoingPositionMs,
                preferredDurationMs: presetUsable ? pairPreset!.durationMs : _crossfadeDurationMs,
                maxDurationMs: 1 << 30,
                policy: _djPolicy,
                preferredKind: presetUsable ? pairPreset?.preferredKind : null,
                allowReviewedLateCue: presetUsable,
              );
        final execution = _djEngine.execution.plan(
          outgoing: profileA,
          incoming: profileB,
          candidate: candidate,
          policy: _djPolicy,
        );
        if (approved != null) {
          await ResonateDiagnostics.recordDj(
            stage: 'media3_approved_plan',
            outcome: !approvedCueIsAhead
                ? 'rejected_stale_cue_replanned'
                : execution.fallback
                    ? 'rejected_replanned'
                    : 'accepted',
            reason: execution.reason,
            songId: incomingSong.id,
            extra: {
              'fromSongId': outgoingSong.id,
              'candidateKind': candidate.kind.name,
              'candidateDurationMs': candidate.durationMs,
            },
          );
        }
        if (!execution.fallback) {
          _activeDjExecutionPlan = execution;

          // Automatic loops are optional embellishments: proposal confidence,
          // active-deck identity and native acceptance must all pass. A rejected
          // loop never blocks the normal Media3 handoff.
          final automaticLoop = const DjAutomaticLoopPlanner().plan(
            profile: profileA,
            currentPositionMs: outgoingPositionMs,
            transitionKind: candidate.kind,
          );
          final media3Session = _media3ProviderSession;
          if (automaticLoop != null &&
              media3Session is PlaybackAutomaticDjLoopBackend &&
              _media3ProviderSessionActive) {
            final loopBackend =
                media3Session as PlaybackAutomaticDjLoopBackend;
            final activeDeckId = _media3ShadowState?.activeDeckId ?? 'A';
            try {
              await loopBackend.setAutomaticDjLoopRange(
                deckId: activeDeckId,
                start: Duration(milliseconds: automaticLoop.startMs),
                end: Duration(milliseconds: automaticLoop.endMs),
                triggerAt: Duration(milliseconds: automaticLoop.triggerAtMs),
                repeatCount: 1,
                expectedMediaId: outgoingSong.id,
              );
              await ResonateDiagnostics.recordDj(
                stage: 'media3_automatic_loop',
                outcome: 'armed',
                reason: automaticLoop.reason,
                songId: outgoingSong.id,
                extra: {
                  'deckId': activeDeckId,
                  'startMs': automaticLoop.startMs,
                  'endMs': automaticLoop.endMs,
                  'triggerAtMs': automaticLoop.triggerAtMs,
                  'bars': automaticLoop.bars,
                  'confidence': automaticLoop.confidence,
                  'repeatCount': 1,
                },
              );
            } catch (error) {
              await ResonateDiagnostics.recordDj(
                stage: 'media3_automatic_loop',
                outcome: 'skipped',
                reason: 'native_loop_rejected: $error',
                songId: outgoingSong.id,
              );
            }
          }
          _lastDjCrossfadeBiasMs = execution.steps
              .where((step) => step.action == 'extend_crossfade')
              .map((step) => (step.parameters['durationMs'] as num?)?.toInt())
              .whereType<int>()
              .fold<int>(0, (bias, duration) =>
                  (duration - candidate.durationMs).clamp(-4000, 8000).toInt());
          _lastDjEnergyScore =
              (candidate.scores['energy'] ?? 0.5).clamp(0.0, 1.0).toDouble();
          _lastDjIncomingBeatMs = profileB.beatGrid.beatMs;
          _lastDjIncomingBpm = profileB.beatGrid.bpm;
          var activeSpeed = 1.0;
          var standbySpeed = 1.0;
          if (_djTempoMatchActive &&
              profileA.beatGrid.bpm != null &&
              profileB.beatGrid.bpm != null) {
            final stretch = _safeProfileTempoStretch(
              profileA,
              profileB,
              candidate: candidate,
              maxStretchPercent: _djMaxStretchPercent,
            );
            if (stretch != null) {
              activeSpeed = stretch.speedOutgoing;
              standbySpeed = stretch.speedIncoming;
              _djStretchSpeedOut = activeSpeed;
              _djStretchSpeedIn = standbySpeed;
            }
          }
          // The execution planner may extend or cap the candidate duration.
          // Pass its validated completion boundary to Media3, not the raw
          // candidate duration, so the actual fade matches the approved plan.
          final executionDurationMs = execution.steps.isNotEmpty
              ? execution.steps.last.atMs
              : candidate.durationMs;
          final outgoingMaterialAfterCueMs =
              (profileA.durationMs ?? outgoingSong.duration.inMilliseconds) -
                  candidate.outgoingStartMs;
          final hasProfileOutgoingCue =
              outgoingMaterialAfterCueMs <= 30000 &&
              outgoingMaterialAfterCueMs >= executionDurationMs + 1200 &&
              (profileA.transitions.safeMixOuts.any(
                    (point) => point.timeMs == candidate.outgoingStartMs,
                  ) ||
                  profileA.transitions.bestOutroMs == candidate.outgoingStartMs);
          final hasPlannedOutgoingCue = approvedCueIsAhead || presetUsable || hasProfileOutgoingCue;
          final seekMs = candidate.incomingStartMs
              .clamp(0, incomingSong.duration.inMilliseconds > 0
                  ? incomingSong.duration.inMilliseconds
                  : candidate.incomingStartMs)
              .toInt();
          _lastDjHandoffAt = DateTime.now();
          _lastDjFromId = outgoingSong.id;
          _lastDjToId = incomingSong.id;
          _lastDjStrategy = candidate.kind.name;
          _lastDjTransitionScore = candidate.score;
          _lastDjTransitionConfidence = candidate.confidence;
          _lastDjTransitionRisks =
              candidate.risks.map((risk) => risk.name).toList();
          _lastDjTransitionDurationMs =
              hasPlannedOutgoingCue ? executionDurationMs : null;
          _lastDjRecoveryAttempts = 0;
          await ResonateDiagnostics.recordDj(
            stage: 'media3_handoff_prepare',
            outcome: 'prepared',
            reason: execution.reason,
            songId: incomingSong.id,
            extra: {
              'kind': candidate.kind.name,
              'incomingStartMs': seekMs,
              'durationMs': hasPlannedOutgoingCue ? executionDurationMs : null,
              'candidateDurationMs': candidate.durationMs,
              'activeSpeed': activeSpeed,
              'standbySpeed': standbySpeed,
              'crossfadeBiasMs': _lastDjCrossfadeBiasMs,
              'risks': _lastDjTransitionRisks,
            },
          );
          notifyListeners();
          return Media3DjTransitionPreparation(
            incomingStartPosition: Duration(milliseconds: seekMs),
            activeSpeed: activeSpeed,
            standbySpeed: standbySpeed,
            outgoingProfile: profileA,
            incomingProfile: profileB,
            transitionKind: candidate.kind,
            outgoingStartPosition: hasPlannedOutgoingCue
                ? Duration(milliseconds: candidate.outgoingStartMs)
                : null,
            transitionDurationMs:
                hasPlannedOutgoingCue ? executionDurationMs : null,
            incomingBassDuckAmount: _djBassDuckAmount(execution),
            incomingBassDuckDurationMs: _djBassDuckDuration(execution),
            transitionSfxTriggerMs: _djSfxTriggerMs(execution),
          );
        }

        // A profile-backed V2 rejection is authoritative. Do not pass the
        // same pair into the legacy planner, which may apply a less
        // conservative tempo stretch and recreate slow-motion/crackle.
        await ResonateDiagnostics.recordDj(
          stage: 'media3_handoff_prepare',
          outcome: 'safe_fallback',
          reason: execution.reason,
          songId: incomingSong.id,
          extra: {
            'planner': 'v2',
            'candidateKind': candidate.kind.name,
            'candidateScore': candidate.score,
            'candidateConfidence': candidate.confidence,
            'risks': candidate.risks.map((risk) => risk.name).toList(),
            'legacyTempoFallbackSkipped': true,
          },
        );
        return const Media3DjTransitionPreparation();
      }
    } catch (error) {
      await ResonateDiagnostics.recordDj(
        stage: 'media3_handoff_prepare',
        outcome: 'fallback',
        reason: 'profile_planning: $error',
        songId: incomingSong.id,
      );
    }

    // The legacy analysis planner remains a safe, player-agnostic fallback.
    try {
      final results = await Future.wait<DjAnalysis>([
        _djAnalysis!.analyzeSongCachedFirst(outgoingSong),
        _djAnalysis!.analyzeSongCachedFirst(incomingSong),
      ]).timeout(const Duration(milliseconds: 2200));
      if (results.length == 2) {
        final analysisA = results[0];
        final analysisB = results[1];
        final plan = await planDjTransitionLearned(
          analysisA: analysisA,
          analysisB: analysisB,
          tempoMatchActive: _djTempoMatchActive,
          beatAlignActive: _djBeatAlignActive,
          maxStretchPercent: _djMaxStretchPercent,
          fromSongId: outgoingSong.id,
          toSongId: incomingSong.id,
          outgoingPositionMs: outgoingPositionMs,
          outgoingDurationMs: outgoingSong.duration.inMilliseconds > 0
              ? outgoingSong.duration.inMilliseconds
              : analysisA.durationMs,
        );
        _lastDjCrossfadeBiasMs = plan.crossfadeBiasMs;
        _lastDjEnergyScore = plan.energyScore.isFinite
            ? plan.energyScore.clamp(0.0, 1.0).toDouble()
            : 0.5;
        var seekMs = 0;
        if (plan.attemptBeatAlign &&
            plan.bpmA != null &&
            plan.bpmB != null) {
          final stretch = plan.stretch;
          final effectiveBpmB = stretch?.effectiveBpm ?? plan.bpmB!;
          final target = plan.usePhraseGrid
              ? computePhraseAlignedSeekMs(
                  bpmA: stretch?.effectiveBpm ?? plan.bpmA!,
                  beatOffsetMsA: analysisA.beatOffsetMs ?? 0,
                  bpmB: effectiveBpmB,
                  beatOffsetMsB: analysisB.beatOffsetMs ?? 0,
                  outgoingPositionMs: outgoingPositionMs,
                  beatsPerPhrase: plan.phraseBeats,
                  maxRelativeDelta: stretch != null ? 0.22 : 0.09,
                )
              : computeBeatAlignedSeekMs(
                  bpmA: stretch?.effectiveBpm ?? plan.bpmA!,
                  beatOffsetMsA: analysisA.beatOffsetMs ?? 0,
                  bpmB: effectiveBpmB,
                  beatOffsetMsB: analysisB.beatOffsetMs ?? 0,
                  outgoingPositionMs: outgoingPositionMs,
                  maxRelativeDelta: stretch != null ? 0.22 : 0.09,
                );
          if (target != null) seekMs = target.inMilliseconds;
        }
        final safeSeekMs = DjIncomingEntryPolicy.normalizeAutomaticEntryMs(
          requestedMs: seekMs,
          durationMs: incomingSong.duration.inMilliseconds > 0
              ? incomingSong.duration.inMilliseconds
              : analysisB.durationMs,
        );
        final lateEntryRejected = safeSeekMs != seekMs;
        final stretch = plan.stretch;
        // A phase solution outside the incoming opening must not skip into
        // the middle of the track. Drop the associated stretch with the seek.
        final activeSpeed = lateEntryRejected ? 1.0 : (stretch?.speedOutgoing ?? 1.0);
        final standbySpeed = lateEntryRejected ? 1.0 : (stretch?.speedIncoming ?? 1.0);
        _lastDjIncomingBeatMs = const <int>[];
        _lastDjIncomingBpm = plan.bpmB;
        _djStretchSpeedOut = activeSpeed;
        _djStretchSpeedIn = standbySpeed;
        _lastDjHandoffAt = DateTime.now();
        _lastDjFromId = outgoingSong.id;
        _lastDjToId = incomingSong.id;
        _lastDjStrategy = plan.strategy;
        _lastDjTransitionConfidence =
            math.min(plan.confidenceA, plan.confidenceB);
        _lastDjTransitionDurationMs = null;
        _lastDjRecoveryAttempts = 0;
        await ResonateDiagnostics.recordDj(
          stage: 'media3_handoff_prepare',
          outcome: 'prepared',
          reason: plan.strategy,
          songId: incomingSong.id,
          bpmA: plan.bpmA,
          bpmB: plan.bpmB,
          extra: {
            ...plan.toDiagExtra(),
            'incomingStartMs': safeSeekMs,
            'requestedIncomingStartMs': seekMs,
            'lateIncomingCueRejected': lateEntryRejected,
            'activeSpeed': activeSpeed,
            'standbySpeed': standbySpeed,
          },
        );
        notifyListeners();
        return Media3DjTransitionPreparation(
          incomingStartPosition: Duration(milliseconds: safeSeekMs),
          activeSpeed: activeSpeed,
          standbySpeed: standbySpeed,
        );
      }
    } catch (error) {
      await ResonateDiagnostics.recordDj(
        stage: 'media3_handoff_prepare',
        outcome: 'fallback',
        reason: 'analysis_planning: $error',
        songId: incomingSong.id,
      );
    }
    return const Media3DjTransitionPreparation();
  }

  Future<void> _recoverDjEngineState({String reason = 'recover'}) async {
    // Media3 owns both physical decks and its own focus/gain policy after
    // provider cutover. Never recover through the retired EnginePair or
    // reactivate the legacy AudioSession: doing so can interrupt or duck the
    // canonical Media3 output when the DJ master toggle is changed.
    final injectedSession = _media3ProviderSession;
    if (injectedSession != null) {
      // An injected Media3 session remains authoritative while it is being
      // prepared. There is no legacy recovery fallback during that window:
      // attempting to inspect A/B players would cross the migration boundary
      // and only produce a guarded StateError before the handoff completes.
      if (!_media3ProviderSessionActive) return;
      final media3 = injectedSession;
      final recoveryTransportEpoch = _userTransportEpoch;
      bool wasPreempted() => recoveryTransportEpoch != _userTransportEpoch;
      try {
        await _restoreDjTransitionSfx();
        if (wasPreempted()) return;
        final userPlaybackSpeed =
            media3.playbackSpeed.clamp(0.5, 2.0).toDouble();
        await media3.setDeckPlaybackSpeeds(
          activeSpeed: userPlaybackSpeed,
          standbySpeed: userPlaybackSpeed,
        );
        if (wasPreempted()) return;
        await media3.setGainFactors(
          trackLevel: _trackLevelingScale,
          preamp: _eqPreampUserScale,
          sleepFade: _sleepFadeScale,
          focusDuck: _isDucked
              ? (_audioFocusLevel == 1 ? 0.18 : MusicProvider._duckLevel)
              : 1.0,
        );
        if (wasPreempted()) return;
        await ResonateDiagnostics.recordDj(
          stage: 'engine_recover',
          outcome: 'applied',
          reason: reason,
          extra: {
            'engine': 'Media3',
            'activeDeck': _media3ShadowState?.activeDeckId ?? 'A',
            'playing': media3.isPlaying,
            'positionMs': media3.position.inMilliseconds,
          },
        );
      } catch (error) {
        debugPrint('Media3 DJ engine recover failed: $error');
      }
      return;
    }
    // Recovery is asynchronous and may overlap a manual track selection. It
    // must never restore master volume on an engine captured before that
    // selection, or it can make the old track audible again.
    final recoveryTransportEpoch = _userTransportEpoch;
    bool wasPreempted() => recoveryTransportEpoch != _userTransportEpoch;
    try {
      await _clearDjStretchSpeeds(outgoing: _playerA, incoming: _playerB);
      if (wasPreempted()) return;
    } catch (_) {}
    try {
      await _restoreDjTransitionSfx();
      if (wasPreempted()) return;
    } catch (_) {}
    try {
      final active = audioPlayer;
      final inactive = inactivePlayer;
      final vol = _eqPreampScale.clamp(0.05, 1.0);
      try {
        await _setLegacySpeed(active, 1.0);
      } catch (_) {}
      if (wasPreempted()) return;
      try {
        await _setLegacySpeed(inactive, 1.0);
      } catch (_) {}
      if (wasPreempted()) return;
      try {
        if ((_userWantsPlaying || _legacyTransport.isPlaying(active)) &&
            _legacyTransport.volume(active) < vol * 0.85) {
          await _setLegacyPlayerVolume(active, vol);
        }
      } catch (_) {}
      if (wasPreempted()) return;
      try {
        await _setLegacyPlayerVolume(inactive, 0.0);
      } catch (_) {}
      if (wasPreempted()) return;
      try {
        final session = await AudioSession.instance;
        await session.setActive(true);
      } catch (_) {}
      if (wasPreempted()) return;
      await ResonateDiagnostics.recordDj(
        stage: 'engine_recover',
        outcome: 'applied',
        reason: reason,
        extra: {
          'activeVolume': _legacyTransport.volume(active),
          'activePlaying': _legacyTransport.isPlaying(active),
          'activeEngine': _activeIsA ? 'A' : 'B',
        },
      );
    } catch (e) {
      debugPrint('DJ engine recover failed: $e');
    }
  }
}


double? _djBassDuckAmount(DjExecutionPlan plan) {
  for (final step in plan.steps) {
    if (step.action == 'duck_incoming_bass') {
      return (step.parameters['amount'] as num?)?.toDouble();
    }
  }
  return null;
}

int? _djSfxTriggerMs(DjExecutionPlan plan) {
  for (final step in plan.steps) {
    if (step.action == 'trigger_sfx') return step.atMs;
  }
  return null;
}

int? _djBassDuckDuration(DjExecutionPlan plan) {
  for (final step in plan.steps) {
    if (step.action == 'duck_incoming_bass') {
      return (step.parameters['durationMs'] as num?)?.toInt();
    }
  }
  return null;
}

/// Immutable output of DJ planning for a Media3 active/standby pair.
class Media3DjTransitionPreparation {
  const Media3DjTransitionPreparation({
    this.incomingStartPosition = Duration.zero,
    this.activeSpeed = 1.0,
    this.standbySpeed = 1.0,
    this.outgoingProfile,
    this.incomingProfile,
    this.transitionKind,
    this.outgoingStartPosition,
    this.transitionDurationMs,
    this.incomingBassDuckAmount,
    this.incomingBassDuckDurationMs,
    this.transitionSfxTriggerMs,
  });

  final Duration incomingStartPosition;
  final double activeSpeed;
  final double standbySpeed;
  final DjTrackProfile? outgoingProfile;
  final DjTrackProfile? incomingProfile;
  final DjTransitionKind? transitionKind;
  /// Selected outgoing mix point from a reviewed cue or live DJ analysis.
  final Duration? outgoingStartPosition;
  /// Validated duration for the selected outgoing mix point.
  final int? transitionDurationMs;
  /// Temporary low-frequency attenuation requested by the execution plan.
  final double? incomingBassDuckAmount;
  final int? incomingBassDuckDurationMs;
  /// Phrase-snapped SFX trigger offset within the validated fade timeline.
  final int? transitionSfxTriggerMs;
}
