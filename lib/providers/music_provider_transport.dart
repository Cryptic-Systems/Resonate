part of 'music_provider.dart';

/// Serialized transport commands separated from the core provider body.
/// Kept in the same Dart library to preserve access to private transport state.
extension MusicProviderTransport on MusicProvider {
/// Short, cancellable transport envelope on the Media3 master gain.
Future<void> _transportGainRamp(
  PlaybackEngineSession session,
  double from,
  double to,
  bool Function() stillOwns,
) async {
  const steps = 6;
  for (var i = 1; i <= steps; i++) {
    if (!stillOwns()) return;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    if (!stillOwns()) return;
    await session.setVolume(from + (to - from) * i / steps);
  }
}

Future<bool> playSong(
    Song song, {
    List<Song>? queue,
    int startIndex = 0,
    bool resumeIfPossible = false,
    int? resumeAtMs,
    bool preserveQueueOrder = false,
  }) {
    if (_disposed) return Future<bool>.value(false);
    // Reject legacy-only providers at the public transport boundary. Keeping
    // this check before coordinator scheduling prevents a superseded or queued
    // source mutation from reporting success for a request that cannot play.
    if (_media3ProviderSession == null) {
      _userWantsPlaying = false;
      isPlaying = false;
      _loadingSource = false;
      unawaited(ResonateDiagnostics.record('playback_rejected_without_media3_session', {
        'songId': song.id,
        'stage': 'play_song_command',
        'legacyFallbackStarted': false,
      }));
      return Future<bool>.value(false);
    }
    final queueMatchesCurrent = queue != null &&
        queue.length == _queue.length &&
        queue.asMap().entries.every((entry) =>
            entry.value.id == _queue[entry.key].id &&
            entry.value.filePath == _queue[entry.key].filePath);
    _queueOrderLocked = preserveQueueOrder ||
        (_queueOrderLocked && queueMatchesCurrent);
    final intentToken = _playbackIntentGate.issue();
    final wasXf = _crossfadeInProgress || _automaticCrossfadeInFlight;
    _cancelAutomaticPlaybackWork();
    if (wasXf) {
      unawaited(ResonateDiagnostics.record('crossfade_preempted_by_user', {
        'stage': 'play_song',
        'requestedSongId': song.id,
        'wasSongId': currentSong?.id,
        'queueIndex': _queueIndex,
      }));
    }
    _lastCompletionSongId = null;
    if (resumeAtMs != null && resumeAtMs > 1500) {
      _resumeSongId = song.id;
      _resumePositionMs = resumeAtMs;
      _resumeStore.bySongId[song.id] = resumeAtMs;
    } else if (resumeIfPossible) {
      final mapped = resumePositionFor(song.id);
      if (mapped != null) {
        _resumeSongId = song.id;
        _resumePositionMs = mapped;
      }
    }
    // Precise resume is a Mode playback policy. Normal/routine modes keep
    // the existing start-from-zero behavior; content/session modes that
    // explicitly require precise resume may restore the saved position.
    final hasExplicitResumePosition =
        resumeAtMs != null && resumeAtMs > ResumePositionStore.minUsefulMs;
    final shouldResume = ResumePositionStore.shouldResume(
      resumeRequested: resumeIfPossible,
      modeAllowsPreciseResume: _modePreciseResume,
      explicitPositionProvided: hasExplicitResumePosition,
      positionMs: _resumePositionMs,
    ) &&
        _resumeSongId == song.id;
    return _serializePlayback(
      () => _playSongInternal(song, queue: queue, startIndex: startIndex, resume: shouldResume, playbackIntentToken: intentToken),
      command: 'play', source: 'normal_player', userInitiated: true, intentToken: intentToken,
      onSuperseded: () async => false,
    );
  }

Future<void> pause({String source = 'normal_player'}) {
    if (_disposed) return Future<void>.value();
    final session = _media3ProviderSession;
    if (session == null) {
      if (source != 'system') {
        _userWantsPlaying = false;
        isPlaying = false;
        notifyListeners();
      }
      return Future<void>.value();
    }
    final intentToken = _playbackIntentGate.issue();
    final fromSystemFocus = source == 'system';
    final fromNoisy = source == 'becoming_noisy';
    if (!fromSystemFocus) {
      _userWantsPlaying = false;
      isPlaying = false;
      _lastUserPauseAt = DateTime.now();
      _volumeFadeGen++;
      _cancelAutomaticPlaybackWork();
      _crossfadeInProgress = false;
      _automaticCrossfadeInFlight = false;
      _repeatSelfHandoffInFlight = false;
      notifyListeners();
    }
    return _serializePlayback(() async {
      try {
        if (!fromSystemFocus) _userWantsPlaying = false;
        final active = (await _ensureMedia3ProviderSessionActive())!;
        // Only user transport pauses use the optional fade. System/noisy
        // interruptions must silence immediately.
        bool ownsPause() => !_disposed &&
            _playbackIntentGate.isCurrent(intentToken) &&
            identical(active, _media3ProviderSession);
        final fadeOut = pauseResumeFadeEnabled &&
            !fromSystemFocus && !fromNoisy && active.isPlaying;
        try {
          if (fadeOut) {
            await _transportGainRamp(active, 1.0, 0.0, ownsPause);
            if (!ownsPause()) return;
          }
          await active.pause();
        } finally {
          // The serialized transport lane owns this temporary master gain.
          // Restore it even when a newer command supersedes this one.
          if (fadeOut && !_disposed && identical(active, _media3ProviderSession)) {
            await active.setVolume(1.0);
          }
        }
        if (_disposed || !_playbackIntentGate.isCurrent(intentToken) || !identical(active, _media3ProviderSession)) return;
        await active.setAudioFocusHandling(false);
        if (_disposed || !_playbackIntentGate.isCurrent(intentToken) || !identical(active, _media3ProviderSession)) return;
        if (active is PlaybackStateRefreshSession) {
          await (active as PlaybackStateRefreshSession).refreshState();
          if (_disposed || !_playbackIntentGate.isCurrent(intentToken) || !identical(active, _media3ProviderSession)) return;
        }
        unawaited(ResonateDiagnostics.record('media3_pause_canonical_only', {
          'legacyEnginesRetired': true,
          'transportEpoch': _userTransportEpoch,
        }));
        this._reconcileMedia3ProviderSession();
        isPlaying = active.isPlaying;
        _isDucked = false;
        _persistResumePosition(force: true);
        _podcastSession.onPaused(currentPosition);
        _audiobookSession.onPaused(currentPosition);
        _modes?.onPlaybackPaused();
        notifyListeners();
        unawaited(ResonateDiagnostics.record('audio_focus_pause', {
          'source': source,
          'userWantsPlaying': _userWantsPlaying,
          'preservedIntent': fromSystemFocus,
          'hardStop': true,
          'noisy': fromNoisy,
        }));
      } catch (_) {}
    }, command: 'pause', source: source, userInitiated: !fromSystemFocus, intentToken: intentToken);
  }

Future<void> nextSong({String source = 'normal_player'}) {
    if (_disposed) return Future<void>.value();
    final session = _media3ProviderSession;
    if (session == null) return Future<void>.value();
    if (_transportInFlight || _loadingSource) {
      _pendingNextSteps = (_pendingNextSteps + 1).clamp(0, 12);
      return Future<void>.value();
    }
    final wasCrossfadeActive = _crossfadeInProgress || _automaticCrossfadeInFlight;
    final intentToken = _playbackIntentGate.issue();
    _cancelAutomaticPlaybackWork();
    if (wasCrossfadeActive) {
      unawaited(ResonateDiagnostics.record('automatic_transition_preempted', {
        'command': 'next',
        'source': source,
        'songId': currentSong?.id,
        'queueIndex': _queueIndex,
      }));
    }
    return _serializePlayback(() async {
      if (!_playbackIntentGate.isCurrent(intentToken) || _queue.isEmpty) return;
      final extra = _pendingNextSteps;
      _pendingNextSteps = 0;
      final steps = 1 + extra;
      _transportInFlight = true;
      try {
        for (var i = 0; i < steps.clamp(1, 12); i++) {
          if (!_playbackIntentGate.isCurrent(intentToken)) break;
          await session.next();
          if (_disposed || !_playbackIntentGate.isCurrent(intentToken) || !identical(session, _media3ProviderSession)) break;
        }
        if (_disposed || !_playbackIntentGate.isCurrent(intentToken) ||
            !identical(session, _media3ProviderSession)) return;
        this._reconcileMedia3ProviderSession();
        isPlaying = session.isPlaying;
        currentPosition = session.position;
        currentDuration = session.duration ?? currentSong?.duration;
        notifyListeners();
      } finally {
        _transportInFlight = false;
        if (!_disposed) unawaited(_refreshTrackLevelingFor(currentSong));
      }
    }, command: 'next', source: source, userInitiated: true, intentToken: intentToken);
  }
Future<void> previousSong({String source = 'normal_player'}) {
    if (_disposed) return Future<void>.value();
    final session = _media3ProviderSession;
    if (session == null) return Future<void>.value();
    final intentToken = _playbackIntentGate.issue();
    _cancelAutomaticPlaybackWork();
    return _serializePlayback(() async {
      _transportInFlight = true;
      try {
        if (!_playbackIntentGate.isCurrent(intentToken)) return;
        await session.previous();
        if (_disposed || !_playbackIntentGate.isCurrent(intentToken) || !identical(session, _media3ProviderSession)) return;
        this._reconcileMedia3ProviderSession();
        isPlaying = session.isPlaying;
        currentPosition = session.position;
        currentDuration = session.duration ?? currentSong?.duration;
        notifyListeners();
      } finally {
        _transportInFlight = false;
        if (!_disposed && _playbackIntentGate.isCurrent(intentToken) &&
            identical(session, _media3ProviderSession)) {
          unawaited(_refreshTrackLevelingFor(currentSong));
        }
      }
    }, command: 'previous', source: source, userInitiated: true, intentToken: intentToken);
  }

Future<void> seek(Duration position, {String source = 'normal_player'}) {
    if (_disposed) return Future<void>.value();
    final intentToken = _playbackIntentGate.issue();
    final injectedSession = _media3ProviderSession;
    if (injectedSession == null) return Future<void>.value();
    // A seek does not need to tear down an idle standby deck. Preserve
    // cancellation when a preload/fade is actually active, but avoid native
    // player and DSP churn for ordinary repeated seeks.
    _cancelAutomaticPlaybackWork(cancelIdleNativeCrossfade: false);
    return _serializePlayback(
      () => _playbackCoordinator.runSeek(() async {
        if (!_playbackIntentGate.isCurrent(intentToken)) return;
        try {
          final session = (await _ensureMedia3ProviderSessionActive())!;
          if (!_playbackIntentGate.isCurrent(intentToken) || _disposed) return;
          if (!identical(injectedSession, _media3ProviderSession) ||
              !identical(session, injectedSession) ||
              !_media3ProviderSessionActive) {
            return;
          }
          final duration = session.duration ?? currentDuration ?? Duration.zero;
          final fromMs = currentPosition.inMilliseconds;
          final safe = Duration(
            milliseconds: position.inMilliseconds.clamp(0, duration.inMilliseconds).toInt(),
          );
          await session.seek(safe);
          if (!_playbackIntentGate.isCurrent(intentToken) || _disposed) return;
          currentPosition = session.position;
          isPlaying = session.isPlaying;
          currentPosition = safe;
          if (_historySession.activeEvent != null) {
            _historySession.positionMs = safe.inMilliseconds;
          }
          // Local seek/replay evidence for Intelligence ranking (no audio content).
          final songId = currentSong?.id;
          if (songId != null && (fromMs - safe.inMilliseconds).abs() > 2500) {
            unawaited(IntelligenceSeekMemory().record(
              songId: songId,
              fromMs: fromMs,
              toMs: safe.inMilliseconds,
            ));
          }
          _persistResumePosition(force: true);

          notifyListeners();
        } catch (e) {
          debugPrint('Seek failed: $e');
        }
      }),
      command: 'seek',
      source: source,
      userInitiated: true,
      intentToken: intentToken,
    );
  }


  /// Remaining public transport operations and queue-aware navigation helpers.
  Future<bool> playQueueIndex(int index) {
    if (_disposed) return Future<bool>.value(false);
    if (_queue.isEmpty || index < 0 || index >= _queue.length) {
      return Future<bool>.value(false);
    }
    final wasCrossfadeActive =
        _crossfadeInProgress || _automaticCrossfadeInFlight;
    final intentToken = _playbackIntentGate.issue();
    // Explicit queue selection has the same priority as Play Song/Next:
    // invalidate any native standby transition before loading the requested
    // occurrence. Clearing only the Dart flags leaves Media3 free to promote
    // its stale preload after the user's selection.
    _cancelAutomaticPlaybackWork();
    if (wasCrossfadeActive) {
      unawaited(ResonateDiagnostics.record('automatic_transition_preempted', {
        'command': 'play_queue_index',
        'songId': currentSong?.id,
        'requestedSongId': _queue[index].id,
        'queueIndex': index,
      }));
    }
    _completionAdvanceInProgress = false;
    _lastCompletionSongId = null;
    return _serializePlayback(
      () => _playSongInternal(
        _queue[index],
        queue: _queue,
        startIndex: index,
        playbackIntentToken: intentToken,
      ),
      command: 'play',
      source: 'normal_player',
      userInitiated: true,
      intentToken: intentToken,
      onSuperseded: () async => false,
    );
  }

  Future<void> resumePlayback({String source = 'normal_player'}) {
    if (_disposed) return Future<void>.value();
    _podcastSession.onResumed(currentPosition);
    _audiobookSession.onResumed(currentPosition);
    _modes?.onPlaybackResumed(currentSong);
    final intentToken = _playbackIntentGate.issue();
    final injectedSession = _media3ProviderSession;
    if (injectedSession == null) {
      _userWantsPlaying = false;
      isPlaying = false;
      notifyListeners();
      return Future<void>.value();
    }
    bool stillOwnsResume([PlaybackEngineSession? session]) =>
        !_disposed &&
        _playbackIntentGate.isCurrent(intentToken) &&
        identical(injectedSession, _media3ProviderSession) &&
        (session == null ||
            (_media3ProviderSessionActive &&
                identical(session, injectedSession)));
    _cancelAutomaticPlaybackWork();
    return _serializePlayback(() async {
      try {
        if (!stillOwnsResume()) return;
        final communicationActive = await _isCommunicationActive();
        if (!stillOwnsResume()) return;
        if (communicationActive) {
          _userWantsPlaying = false;
          isPlaying = false;
          await ResonateDiagnostics.record('playback_blocked_communication', {
            'source': source,
            'songId': currentSong?.id,
          });

          notifyListeners();
          return;
        }
        {
          final session = await _ensureMedia3ProviderSessionActive();
          if (session == null || !stillOwnsResume(session)) return;

          // Session activation is asynchronous. A call or a newer transport
          // intent can arrive while it is starting; neither may be overwritten
          // by this now-stale resume request.
          if (await _isCommunicationActive()) {
            if (!stillOwnsResume(session)) return;
            _userWantsPlaying = false;
            isPlaying = false;
            await session.setAudioFocusHandling(false);
            await ResonateDiagnostics.record(
              'playback_blocked_communication_after_media3_activation',
              {'source': source, 'songId': currentSong?.id},
            );

            notifyListeners();
            return;
          }
          if (!stillOwnsResume(session)) return;

          await session.setAudioFocusHandling(true);
          // Focus handling itself crosses the platform boundary. Revalidate
          // both communication policy and transport ownership before play.
          if (!stillOwnsResume(session)) {
            try {
              await session.setAudioFocusHandling(false);
            } catch (_) {}
            return;
          }
          if (await _isCommunicationActive()) {
            if (!stillOwnsResume(session)) {
              try {
                await session.setAudioFocusHandling(false);
              } catch (_) {}
              return;
            }
            _userWantsPlaying = false;
            isPlaying = false;
            await session.setAudioFocusHandling(false);
            await ResonateDiagnostics.record(
              'playback_blocked_communication_after_media3_focus',
              {'source': source, 'songId': currentSong?.id},
            );

            notifyListeners();
            return;
          }
          if (!stillOwnsResume(session)) {
            try {
              await session.setAudioFocusHandling(false);
            } catch (_) {}
            return;
          }

          _userWantsPlaying = true;
          _isDucked = false;
          if (session.currentSong == null && currentSong != null) {
            await _playSongInternal(
              currentSong!,
              queue: _queue,
              startIndex: _queueIndex,
              resume: true,
              playbackIntentToken: intentToken,
            );
          } else {
            final fadeIn = pauseResumeFadeEnabled && source != 'system';
            try {
              if (fadeIn) await session.setVolume(0.0);
              if (!stillOwnsResume(session)) return;
              await session.play();
              if (fadeIn && stillOwnsResume(session)) {
                await _transportGainRamp(
                  session, 0.0, 1.0, () => stillOwnsResume(session),
                );
              }
            } finally {
              if (fadeIn && !_disposed && identical(session, _media3ProviderSession)) {
                await session.setVolume(1.0);
              }
            }
          }
          if (!stillOwnsResume(session)) return;
          this._reconcileMedia3ProviderSession();
          isPlaying = session.isPlaying;
          currentPosition = session.position;
          currentDuration = session.duration ?? currentSong?.duration;

          notifyListeners();
        }
      } catch (e) {
        debugPrint('resumePlayback failed: $e');
      }
    }, command: 'play', source: source, userInitiated: source != 'system', intentToken: intentToken);
  }

  Future<void> togglePlayPause({String source = 'normal_player'}) {
    if (_media3ProviderSession == null) return Future<void>.value();
    // The UI/intent flags can remain optimistic while an OEM player has
    // actually stopped. Decide from both engines' native state so the mini
    // player can recover playback instead of repeatedly issuing pause.
    final nativePlaybackActive = _media3ProviderSession!.isPlaying;
    if (nativePlaybackActive) {
      return this.pause(source: source);
    }
    return resumePlayback(source: source);
  }




  Future<void> stop({String source = 'normal_player'}) {
    if (_disposed) return Future<void>.value();
    if (_media3ProviderSession == null) {
      _userWantsPlaying = false;
      isPlaying = false;
      currentPosition = Duration.zero;
      notifyListeners();
      return Future<void>.value();
    }
    final intentToken = _playbackIntentGate.issue();
    _cancelAutomaticPlaybackWork();
    final injectedSession = _media3ProviderSession;
    return _serializePlayback(() async {
      bool stillOwnsStop([PlaybackEngineSession? active]) =>
          !_disposed &&
          _playbackIntentGate.isCurrent(intentToken) &&
          identical(injectedSession, _media3ProviderSession) &&
          (active == null ||
              (_media3ProviderSessionActive &&
                  identical(active, injectedSession)));
      if (!stillOwnsStop()) return;
      _userWantsPlaying = false;
      _podcastSession.onStopped(currentPosition);
      _audiobookSession.onStopped(currentPosition);
      _modes?.onPlaybackStopped();
      await _finishHistoryEvent();
      if (!stillOwnsStop()) return;
      final active = await _ensureMedia3ProviderSessionActive();
      if (active == null || !stillOwnsStop(active)) return;
      await active.stop();
      if (!stillOwnsStop(active)) return;
      await active.setAudioFocusHandling(false);
      if (!stillOwnsStop(active)) return;
      isPlaying = false;
      currentPosition = Duration.zero;
      // Media3 owns focus and abandons it when native focus handling is disabled.
      notifyListeners();
      unawaited(ResonateDiagnostics.record('audio_focus_stop', {'source': source}));
    }, command: 'stop', source: source, userInitiated: true, intentToken: intentToken);
  }
  Future<void> setQueue(List<Song> songs, {int startIndex = 0}) async {
    if (_disposed) return;
    if (songs.isEmpty) {
      // Clearing the queue is a user transport command too. Invalidate any
      // in-flight preload/fade immediately, before waiting for serialized
      // native work, so a stale transition cannot promote its standby deck.
      final intentToken = _playbackIntentGate.issue();
      _cancelAutomaticPlaybackWork();
      await _serializePlayback(() async {
        if (!_playbackIntentGate.isCurrent(intentToken)) return;
        await _finishHistoryEvent();
        if (!_playbackIntentGate.isCurrent(intentToken)) return;
        _queue = <Song>[];
        _queueIndex = 0;
        _queueOrderLocked = false;
        final session = _media3ProviderSession;
        if (session != null) {
          final active = (await _ensureMedia3ProviderSessionActive())!;
          if (!_playbackIntentGate.isCurrent(intentToken)) return;
          await active.clearQueue();
          // A newer Play/Next command may have arrived while native queue
          // clearing was pending. Do not let this older clear stop its audio.
          if (!_playbackIntentGate.isCurrent(intentToken)) return;
          await active.stop();
        }
        if (!_playbackIntentGate.isCurrent(intentToken)) return;
        await _persistQueue();
        notifyListeners();
      }, command: 'set_queue_empty', source: 'normal_player',
          userInitiated: true, intentToken: intentToken);
      return;
    }
    final index = startIndex.clamp(0, songs.length - 1).toInt();
    await this.playSong(songs[index], queue: songs, startIndex: index);
  }
}