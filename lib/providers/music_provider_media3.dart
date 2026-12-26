part of 'music_provider.dart';

/// Canonical provider integration for the injected Media3 session.
/// Every method here reads and writes the same session; just_audio is not a
/// fallback once the handoff has been committed.
extension MusicProviderMedia3 on MusicProvider {
  // The optional scratch-release backend is deliberately not invoked by normal
  // transport; jog gestures remain one-shot seeks until audible scratch is validated.
  Future<void> _preloadNextForMedia3Crossfade() async {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive ||
        !effectiveCrossfadeEnabled || _crossfadePreloadInFlight ||
        (!canCrossfadeNext && !_crossfadeInProgress)) return;
    // Media3 can keep its native ramp alive while Flutter's Activity is
    // recreated. Never replace the standby decoder owned by that live fade.
    if (CrossfadeRuntime.nativeTransitionOwnsDecks(session.crossfadeStatus)) {
      return;
    }
    final next = _crossfadeTargetSong;
    final nextIndex = _crossfadeTargetIndex;
    final outgoing = currentSong;
    final outgoingIndex = _queueIndex;
    final alreadyPreparedForOccurrence =
        _preloadedNextSongId == next?.id &&
        _preloadedNextQueueIndex == nextIndex &&
        _preloadedNextPath == next?.filePath.trim() &&
        _preloadedOutgoingSongId == outgoing?.id &&
        _preloadedOutgoingQueueIndex == outgoingIndex &&
        _preloadedOutgoingPath == outgoing?.filePath.trim();
    if (next == null || outgoing == null || nextIndex < 0 ||
        alreadyPreparedForOccurrence) return;

    final generation = _automaticTransitionGeneration;
    final transportEpoch = _userTransportEpoch;
    final preloadGeneration = ++_media3PreloadGeneration;
    bool stillOwnsPreload() =>
        preloadGeneration == _media3PreloadGeneration &&
        generation == _automaticTransitionGeneration &&
        transportEpoch == _userTransportEpoch &&
        _media3ProviderSessionActive &&
        effectiveCrossfadeEnabled &&
        _queueIndex == outgoingIndex &&
        currentSong?.id == outgoing.id &&
        currentSong?.filePath.trim() == outgoing.filePath.trim() &&
        _crossfadeTargetSong?.id == next.id &&
        _crossfadeTargetSong?.filePath.trim() == next.filePath.trim() &&
        _crossfadeTargetIndex == nextIndex &&
        nextIndex < _queue.length &&
        _queue[nextIndex].id == next.id &&
        _queue[nextIndex].filePath.trim() == next.filePath.trim();
    _crossfadePreloadInFlight = true;
    try {
      final repeatSelf = _repeatMode == PlaybackRepeatMode.one &&
          next.id == outgoing.id &&
          nextIndex == outgoingIndex;
      if (!repeatSelf &&
          _djAnalysis != null &&
          (_djBeatAlignActive || _djTempoMatchActive || _djSfxActive)) {
        _djAnalysis!.scheduleAnalyze(outgoing);
        _djAnalysis!.scheduleAnalyze(next);
        final start = _queueIndex + 1;
        final end = (start + 4).clamp(0, _queue.length);
        for (var i = start; i < end; i++) {
          if (i != nextIndex) _djAnalysis!.scheduleAnalyze(_queue[i]);
        }
      }

      // A self-loop is a transport continuity operation, not a DJ transition:
      // start the incoming copy at zero with neutral speed/EQ and no phrase cue.
      // Deck-speed commands are absolute Media3 playback rates. The DJ
      // planner returns relative tempo-match factors, so compose those with
      // the listener's canonical rate instead of replacing (for example) a
      // 1.3x preference with the planner's default 1.0x during ordinary preload.
      final userPlaybackSpeed =
          session.playbackSpeed.clamp(0.5, 2.0).toDouble();
      final preparation = repeatSelf
          ? const Media3DjTransitionPreparation()
          : await _prepareMedia3DjHandoff(
              outgoingSong: outgoing,
              incomingSong: next,
              outgoingPositionMs: session.position.inMilliseconds,
            );
      if (!stillOwnsPreload()) return;
      final deckPreparation = Media3DjTransitionPreparation(
        incomingStartPosition: preparation.incomingStartPosition,
        activeSpeed: (userPlaybackSpeed * preparation.activeSpeed)
            .clamp(0.5, 2.0).toDouble(),
        standbySpeed: (userPlaybackSpeed * preparation.standbySpeed)
            .clamp(0.5, 2.0).toDouble(),
        outgoingProfile: preparation.outgoingProfile,
        incomingProfile: preparation.incomingProfile,
        transitionKind: preparation.transitionKind,
        outgoingStartPosition: preparation.outgoingStartPosition,
        transitionDurationMs: preparation.transitionDurationMs,
        incomingBassDuckAmount: preparation.incomingBassDuckAmount,
        incomingBassDuckDurationMs: preparation.incomingBassDuckDurationMs,
        transitionSfxTriggerMs: preparation.transitionSfxTriggerMs,
      );
      await session.preloadNext(
        next,
        queueIndex: nextIndex,
        startPosition: deckPreparation.incomingStartPosition,
      );
      if (!stillOwnsPreload()) return;
      await session.setDeckPlaybackSpeeds(
        activeSpeed: deckPreparation.activeSpeed,
        standbySpeed: deckPreparation.standbySpeed,
      );
      if (!stillOwnsPreload()) return;
      _media3DjTransitionPreparation = deckPreparation;
      _preloadedNextSongId = next.id;
      if (repeatSelf) {
        _repeatSelfHandoffArmed = true;
        _repeatSelfTargetSongId = next.id;
      }
      _preloadedNextQueueIndex = nextIndex;
      _preloadedNextPath = next.filePath.trim();
      _preloadedOutgoingSongId = outgoing.id;
      _preloadedOutgoingQueueIndex = outgoingIndex;
      _preloadedOutgoingPath = outgoing.filePath.trim();
      final activeDeckId = _media3ShadowState?.activeDeckId ?? 'A';
      final standbyDeckId = activeDeckId == 'A' ? 'B' : 'A';
      unawaited(_applyMedia3DspAnalysisHint(
        song: next,
        deckId: standbyDeckId,
        standby: true,
      ));
      await ResonateDiagnostics.record('media3_crossfade_preloaded', {
        'outgoingSongId': outgoing.id,
        'incomingSongId': next.id,
        'outgoingQueueIndex': outgoingIndex,
        'incomingQueueIndex': nextIndex,
        'incomingStartMs': deckPreparation.incomingStartPosition.inMilliseconds,
        'activeSpeed': deckPreparation.activeSpeed,
        'standbySpeed': deckPreparation.standbySpeed,
      });
    } catch (error) {
      if (stillOwnsPreload()) {
        _preloadedNextSongId = null;
        _media3DjTransitionPreparation = null;
        // A preload may fail after tempo matching has partially reached the
        // native decks. Treat overlay removal and speed restoration as
        // independent teardown operations so one native failure cannot leave
        // the standby deck at a DJ stretch rate.
        final cleanupErrors = <String>[];
        try {
          await session.clearDeckEqOverlay(deck: 'standby');
        } catch (cleanupError) {
          cleanupErrors.add('clear_standby_overlay: $cleanupError');
        }
        if (stillOwnsPreload()) {
          try {
            await session.setDeckPlaybackSpeeds(
              activeSpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
              standbySpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
            );
          } catch (cleanupError) {
            cleanupErrors.add('reset_deck_speeds: $cleanupError');
          }
        }
        await ResonateDiagnostics.record('transition_failed', {
          'engine': 'media3',
          'stage': 'preload',
          'outgoingSongId': outgoing.id,
          'incomingSongId': next.id,
          'outgoingQueueIndex': outgoingIndex,
          'incomingQueueIndex': nextIndex,
          'queueIndex': _queueIndex,
          'queueLength': _queue.length,
          'transitionGeneration': generation,
          'transportEpoch': transportEpoch,
          'error': error.toString(),
          'cleanupErrors': cleanupErrors,
        });
        await ResonateDiagnostics.record('media3_crossfade_preload_failed', {
          'songId': next.id,
          'error': error.toString(),
          'cleanupErrors': cleanupErrors,
        });
      }
    } finally {
      if (preloadGeneration == _media3PreloadGeneration) {
        _crossfadePreloadInFlight = false;
      }
      _drainPendingMedia3Completion();
    }
  }

  Future<void> _runMedia3AutomaticCrossfade() async {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) return;
    // The native service owns a transition that outlived the Flutter Activity.
    // Let its state stream reconcile the promotion; issuing another crossfade
    // would cancel/reload the already-playing standby deck.
    if (CrossfadeRuntime.nativeTransitionOwnsDecks(session.crossfadeStatus)) {
      unawaited(ResonateDiagnostics.record('media3_crossfade_reconnect_observed', {
        'crossfadeStatus': session.crossfadeStatus,
        'activeDeckId': _media3ShadowState?.activeDeckId,
        'incomingMediaId': _media3ShadowState?.incomingMediaId,
        'currentSongId': currentSong?.id,
        'queueIndex': _queueIndex,
      }));
      return;
    }
    if (_transportInFlight || _loadingSource || _userTransportPending) {
      _automaticCrossfadeInFlight = false;
      _crossfadeInProgress = false;
      _transitionArmedAt = null;
      _drainPendingMedia3Completion();
      return;
    }
    final outgoingSong = currentSong;
    final outgoingIndex = _queueIndex;
    final nextSong = _crossfadeTargetSong;
    final nextIndex = _crossfadeTargetIndex;
    if (outgoingSong == null || nextSong == null || nextIndex < 0 ||
        !session.isPlaying) {
      _automaticCrossfadeInFlight = false;
      _crossfadeInProgress = false;
      _transitionArmedAt = null;
      _drainPendingMedia3Completion();
      return;
    }

    unawaited(ResonateDiagnostics.record('transition_requested', {
      'engine': 'media3',
      'outgoingSongId': outgoingSong.id,
      'incomingSongId': nextSong.id,
      'outgoingQueueIndex': outgoingIndex,
      'incomingQueueIndex': nextIndex,
      'queueLength': _queue.length,
      'upcomingSongIds': _queue.skip(outgoingIndex + 1).take(5).map((song) => song.id).toList(),
      'repeatMode': _repeatMode.name,
      'transportEpoch': _userTransportEpoch,
      'crossfadeStatus': session.crossfadeStatus,
    }));

    var transitionGeneration = _automaticTransitionGeneration;
    final controlLease = await playbackControlArbiter.acquire(
      owner: 'media3_automatic_crossfade',
      priority: PlaybackControlPriority.automatic,
      onRevoked: (revocation) => _onPlaybackControlLeaseRevoked(
        transitionGeneration: transitionGeneration,
        revocation: revocation,
      ),
    );
    if (controlLease == null) {
      unawaited(ResonateDiagnostics.record('transition_failed', {
        'engine': 'media3',
        'stage': 'control_lease',
        'reason': 'control_lease_unavailable',
        'outgoingSongId': outgoingSong.id,
        'incomingSongId': nextSong.id,
        'outgoingQueueIndex': outgoingIndex,
        'incomingQueueIndex': nextIndex,
        'queueIndex': _queueIndex,
        'queueLength': _queue.length,
        'transportEpoch': _userTransportEpoch,
        'activeOwner': playbackControlArbiter.activeOwner,
      }));
      _automaticCrossfadeInFlight = false;
      _crossfadeInProgress = false;
      _transitionArmedAt = null;
      _drainPendingMedia3Completion();
      return;
    }
    final generation = _authority.beginAutomatic('media3_automatic_crossfade');
    transitionGeneration = ++_automaticTransitionGeneration;
    final transportEpoch = _userTransportEpoch;
    final outgoingDeckId = _media3ShadowState?.activeDeckId ?? 'A';
    bool stillOwnsTransition() =>
        controlLease.isCurrent &&
        _media3ProviderSessionActive &&
        !_disposed &&
        _userWantsPlaying &&
        !_recentlyUserPaused &&
        transportEpoch == _userTransportEpoch &&
        transitionGeneration == _automaticTransitionGeneration &&
        !_authority.isStale(generation) &&
        !_transportInFlight &&
        !_userTransportPending;
    bool targetOccurrenceIsCurrent() =>
        _queueIndex == outgoingIndex &&
        currentSong?.id == outgoingSong.id &&
        currentSong?.filePath.trim() == outgoingSong.filePath.trim() &&
        _crossfadeTargetSong?.id == nextSong.id &&
        _crossfadeTargetSong?.filePath.trim() == nextSong.filePath.trim() &&
        _crossfadeTargetIndex == nextIndex &&
        nextIndex < _queue.length &&
        _queue[nextIndex].id == nextSong.id &&
        _queue[nextIndex].filePath.trim() == nextSong.filePath.trim();
    final repeatSelfHandoff = _repeatMode == PlaybackRepeatMode.one &&
        outgoingSong.id == nextSong.id &&
        outgoingIndex == nextIndex;
    final transitionFeedback = DjActionExecutionFeedback(
      actionId: 'transition:${outgoingSong.id}:${nextSong.id}:$transitionGeneration',
      generation: transitionGeneration,
    );
    unawaited(ResonateDiagnostics.recordDj(
      stage: 'media3_transition_execution',
      outcome: 'planned',
      reason: repeatSelfHandoff ? 'repeat_one_handoff' : 'automatic_crossfade',
      songId: nextSong.id,
      extra: transitionFeedback.toMap(),
    ));
    bool preloadMatchesTargetOccurrence() =>
        _preloadedNextSongId == nextSong.id &&
        _preloadedNextQueueIndex == nextIndex &&
        _preloadedNextPath == nextSong.filePath.trim() &&
        _preloadedOutgoingSongId == outgoingSong.id &&
        _preloadedOutgoingQueueIndex == outgoingIndex &&
        _preloadedOutgoingPath == outgoingSong.filePath.trim();

    _crossfadeInProgress = true;
    _transitionArmedAt = DateTime.now();
    Duration? incomingPositionAtPromotion;
    try {
      // A preload can still be decoding when the end-window trigger arrives.
      // Wait for the in-flight session command rather than racing a second
      // standby replacement against it.
      for (var wait = 0; _crossfadePreloadInFlight && wait < 80; wait++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        if (!stillOwnsTransition()) return;
      }
      if (_crossfadePreloadInFlight) {
        // A slow local decoder is not a failed preload. Replacing the active
        // queue here would stop the outgoing track while the standby deck is
        // still preparing, which is especially audible at a reviewed phrase
        // boundary. Leave playback untouched; the next position tick will
        // retry once the in-flight preload has either completed or failed.
        await ResonateDiagnostics.recordDj(
          stage: 'media3_preload',
          outcome: 'deferred_still_preparing',
          reason: 'standby_preload_exceeded_transition_wait_window',
          songId: nextSong.id,
          extra: {
            'waitWindowMs': 2000,
            'positionMs': session.position.inMilliseconds,
            'remainingMs': session.duration == null
                ? null
                : session.duration!.inMilliseconds -
                    session.position.inMilliseconds,
          },
        );
        return;
      }
      var preparation = _media3DjTransitionPreparation;
      if (!preloadMatchesTargetOccurrence() || preparation == null) {
        await _preloadNextForMedia3Crossfade();
        preparation = _media3DjTransitionPreparation;
      }
      if (!stillOwnsTransition()) return;
      if (!preloadMatchesTargetOccurrence()) {
        // A failed standby decode is not permission to interrupt the active
        // track with a queue reload. Clean up the unused deck and let Media3's
        // canonical queue completion advance gaplessly when the outgoing item
        // ends. The next track remains selected in the native queue.
        await session.cancelCrossfade();
        if (!stillOwnsTransition()) return;
        await session.clearDeckEqOverlay(deck: 'standby');
        if (!stillOwnsTransition()) return;
        await session.setDeckPlaybackSpeeds(
          activeSpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
          standbySpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
        );
        if (!stillOwnsTransition()) return;
        _crossfadeRuntime.deferTransition(
          outgoingSongId: outgoingSong.id,
          outgoingQueueIndex: outgoingIndex,
          outgoingPath: outgoingSong.filePath.trim(),
          incomingSongId: nextSong.id,
          incomingQueueIndex: nextIndex,
          incomingPath: nextSong.filePath.trim(),
        );
        _preloadedNextSongId = null;
        _media3DjTransitionPreparation = null;
        await ResonateDiagnostics.recordDj(
          stage: 'media3_preload',
          outcome: 'deferred_to_gapless_completion',
          reason: 'standby_preload_failed',
          songId: nextSong.id,
          extra: {
            'outgoingSongId': outgoingSong.id,
            'queueIndex': nextIndex,
            'positionMs': session.position.inMilliseconds,
          },
        );
        return;
      }

      final djActive = !repeatSelfHandoff && _djHandoffsLive;
      final plannedDurationMs = repeatSelfHandoff
          ? null
          : preparation?.transitionDurationMs;
      final plannedCueMs = repeatSelfHandoff
          ? null
          : preparation?.outgoingStartPosition?.inMilliseconds;
      var hasPlannedCue = false;

      // A selected outgoing mix point is a time on the outgoing deck, not permission
      // to start the fade immediately. Wait for that musical boundary while
      // playback continues. If it cannot be reached in a bounded window, use
      // the ordinary safe fade.
      if (plannedCueMs != null) {
        final initialPositionMs = session.position.inMilliseconds;
        if (plannedCueMs >= initialPositionMs - 250) {
          final cueWait = Stopwatch()..start();
          while (session.position.inMilliseconds + 80 < plannedCueMs) {
            if (!stillOwnsTransition() ||
                !session.isPlaying ||
                session.currentSong?.id != outgoingSong.id ||
                session.queueIndex != _queueIndex ||
                _crossfadeTargetSong?.id != nextSong.id ||
                _crossfadeTargetIndex != nextIndex) {
              await ResonateDiagnostics.recordDj(
                stage: 'media3_transition_cue',
                outcome: 'cancelled_before_cue',
                reason: 'playback_or_queue_ownership_changed',
                songId: nextSong.id,
                extra: {'cueMs': plannedCueMs},
              );
              return;
            }
            if (cueWait.elapsed >= const Duration(seconds: 20)) break;
            await Future<void>.delayed(const Duration(milliseconds: 24));
          }
          hasPlannedCue =
              session.position.inMilliseconds + 250 >= plannedCueMs;
          await ResonateDiagnostics.recordDj(
            stage: 'media3_transition_cue',
            outcome: hasPlannedCue ? 'reached' : 'wait_window_expired',
            reason: hasPlannedCue
                ? 'outgoing_mix_point_reached'
                : 'cue_not_reached_in_time',
            songId: nextSong.id,
            extra: {
              'cueMs': plannedCueMs,
              'positionMs': session.position.inMilliseconds,
              'waitMs': cueWait.elapsedMilliseconds,
            },
          );
        } else {
          await ResonateDiagnostics.recordDj(
            stage: 'media3_transition_cue',
            outcome: 'stale',
            reason: 'outgoing_mix_point_already_passed',
            songId: nextSong.id,
            extra: {
              'cueMs': plannedCueMs,
              'positionMs': initialPositionMs,
            },
          );
        }
      }

      final effectivePlannedDurationMs =
          hasPlannedCue ? plannedDurationMs : null;
      final configuredDurationMs = effectivePlannedDurationMs != null
          ? Media3TransitionDurationPolicy.planned(effectivePlannedDurationMs)
          : CrossfadeOrchestrator.executionDurationMs(
              configuredDurationMs: _crossfadeDurationMs,
              djActive: djActive,
              djBiasMs: _lastDjCrossfadeBiasMs,
            );
      final remainingMs = session.duration == null
          ? null
          : session.duration!.inMilliseconds - session.position.inMilliseconds;
      if (remainingMs == null) {
        throw StateError('Media3 crossfade trigger has no validated duration.');
      }
      // The native fade clock runs in wall time, while Media3 position is
      // media time. Convert the remaining window using the active deck speed
      // so a fast-tempo track cannot end before the crossfade finishes.
      final activePlaybackSpeed =
          session.playbackSpeed.clamp(0.5, 2.0).toDouble();
      final remainingPlaybackMs =
          _crossfadeRuntime.wallTimeRemainingMilliseconds(
        mediaTimeRemainingMs: remainingMs,
        playbackSpeed: activePlaybackSpeed,
      );
      if (remainingPlaybackMs < 1200) {
        // A standby deck that finishes preparing too close to the outgoing
        // track's end must not force a queue reload. Let the canonical Media3
        // queue completion path advance naturally; tear down only the unused
        // transition resources and leave the active deck untouched.
        await session.cancelCrossfade();
        if (!stillOwnsTransition()) return;
        await session.clearDeckEqOverlay(deck: 'standby');
        if (!stillOwnsTransition()) return;
        await session.setDeckPlaybackSpeeds(
          activeSpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
          standbySpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
        );
        if (!stillOwnsTransition()) return;
        _crossfadeRuntime.deferTransition(
          outgoingSongId: outgoingSong.id,
          outgoingQueueIndex: outgoingIndex,
          outgoingPath: outgoingSong.filePath.trim(),
          incomingSongId: nextSong.id,
          incomingQueueIndex: nextIndex,
          incomingPath: nextSong.filePath.trim(),
        );
        _preloadedNextSongId = null;
        _media3DjTransitionPreparation = null;
        await ResonateDiagnostics.recordDj(
          stage: 'media3_crossfade',
          outcome: 'deferred_to_gapless_completion',
          reason: 'standby_ready_inside_unsafe_fade_tail',
          songId: nextSong.id,
          extra: {
            'remainingMs': remainingMs,
            'remainingPlaybackMs': remainingPlaybackMs,
            'activePlaybackSpeed': activePlaybackSpeed,
            'minimumFadeWindowMs': 1200,
          },
        );
        return;
      }
      if (!hasPlannedCue && remainingPlaybackMs > configuredDurationMs + 4500) {
        if (plannedCueMs != null) {
          // A reviewed cue that is stale or not yet reached must never turn
          // into an immediate queue advance. Leave the outgoing deck playing
          // and let the normal end-window trigger retry with a safe crossfade.
          await ResonateDiagnostics.recordDj(
            stage: 'media3_transition_cue',
            outcome: 'deferred_to_safe_crossfade',
            reason: 'phrase_boundary_not_executable_yet',
            songId: nextSong.id,
            extra: {
              'cueMs': plannedCueMs,
              'positionMs': session.position.inMilliseconds,
              'remainingMs': remainingMs,
            },
          );
          return;
        }
        await ResonateDiagnostics.recordDj(
          stage: 'media3_crossfade',
          outcome: 'deferred_early_trigger',
          reason: 'scheduler_executor_window_mismatch',
          songId: nextSong.id,
          extra: {
            'remainingPlaybackMs': remainingPlaybackMs,
            'configuredDurationMs': configuredDurationMs,
            'activePlaybackSpeed': activePlaybackSpeed,
            'retryOnNextPositionTick': true,
          },
        );
        return;
      }
      // Never let the outgoing deck reach ENDED before the native fade can
      // promote the prepared deck. Keep the small tail guard used by the
      // previous provider-owned crossfade implementation.
      final durationMs = remainingPlaybackMs < configuredDurationMs
          ? (remainingPlaybackMs - 150).clamp(500, configuredDurationMs).toInt()
          : configuredDurationMs;

      // Media3GainPolicy is the only output-gain owner for this session.
      // Refresh its composed factors from current provider state; never flatten
      // them into a stale setVolume snapshot around the native fade.
      await _applyActiveMasterVolume();
      if (!stillOwnsTransition()) return;
      if (!repeatSelfHandoff && _djSfxActive) {
        final plannedSfxMs = preparation?.transitionSfxTriggerMs;
        final plannedSfxDelay = plannedSfxMs == null
            ? Duration.zero
            : _snapSfxDelayToPhrase(
                planned: Duration(
                  milliseconds: plannedSfxMs.clamp(0, durationMs - 120).toInt(),
                ),
                fadeMs: durationMs,
                outgoingProfile: preparation?.outgoingProfile,
              );
        // Asset verification and Media3 decoder startup happen after the
        // trigger. Reserve enough of the blend for that work to complete;
        // a cue scheduled 120 ms before promotion was routinely cancelled by
        // normal transition cleanup before its sample could become audible.
        final latestUsefulSfxStartMs = (durationMs - 1200).clamp(0, durationMs);
        final sfxDelay = Duration(
          milliseconds: plannedSfxDelay.inMilliseconds
              .clamp(0, latestUsefulSfxStartMs)
              .toInt(),
        );
        await _engageDjTransitionSfx(
          energyScore: _lastDjEnergyScore,
          transitionKind: preparation?.transitionKind,
          delay: sfxDelay,
          outgoingProfile: preparation?.outgoingProfile,
        );
      }
      if (!stillOwnsTransition()) return;
      if (!targetOccurrenceIsCurrent() || !preloadMatchesTargetOccurrence()) {
        await session.cancelCrossfade();
        if (!stillOwnsTransition()) return;
        await session.clearDeckEqOverlay(deck: 'standby');
        if (!stillOwnsTransition()) return;
        await session.setDeckPlaybackSpeeds(
          activeSpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
          standbySpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
        );
        if (!stillOwnsTransition()) return;
        _preloadedNextSongId = null;
        _media3DjTransitionPreparation = null;
        await ResonateDiagnostics.record('media3_crossfade_target_rejected', {
          'outgoingSongId': outgoingSong.id,
          'outgoingQueueIndex': outgoingIndex,
          'incomingSongId': nextSong.id,
          'incomingQueueIndex': nextIndex,
          'reason': 'queue_occurrence_changed_before_native_fade',
        });
        return;
      }

      await ResonateDiagnostics.record('transition_started', {
        'engine': 'media3',
        'outgoingSongId': outgoingSong.id,
        'incomingSongId': nextSong.id,
        'queueIndex': nextIndex,
        'outgoingQueueIndex': outgoingIndex,
        'queueLength': _queue.length,
        'durationMs': durationMs,
        'remainingMs': remainingMs,
        'incomingStartMs': preparation?.incomingStartPosition.inMilliseconds ?? 0,
        'activeSpeed': preparation?.activeSpeed ?? 1.0,
        'standbySpeed': preparation?.standbySpeed ?? 1.0,
        'transitionGeneration': transitionGeneration,
        'transportEpoch': transportEpoch,
        'activeDeckId': outgoingDeckId,
      });
      await ResonateDiagnostics.record('media3_crossfade_start', {
        'outgoingSongId': outgoingSong.id,
        'incomingSongId': nextSong.id,
        'queueIndex': nextIndex,
        'outgoingQueueIndex': outgoingIndex,
        'durationMs': durationMs,
        'remainingMs': remainingMs,
        'incomingStartMs': preparation?.incomingStartPosition.inMilliseconds ?? 0,
        'activeSpeed': preparation?.activeSpeed ?? 1.0,
        'standbySpeed': preparation?.standbySpeed ?? 1.0,
      });
      if (repeatSelfHandoff) {
        _repeatSelfHandoffArmed = false;
        _repeatSelfHandoffInFlight = true;
        _repeatSelfFadeExecuting = true;
        _repeatSelfTargetSongId = nextSong.id;
      }
      // Pairwise level matching is based on the two cached PCM profiles.
      // The native Media3 gain composer applies this only to the standby deck;
      // master volume, track leveling, manual channel gain and crossfade curves
      // remain independent. Missing/weak measurements simply skip the trim.
      if (djActive && !repeatSelfHandoff &&
          session is PlaybackAutomaticDjGainBackend) {
        final pairMatch = DjAutomaticGainMatch.plan(
          outgoing: preparation?.outgoingProfile,
          incoming: preparation?.incomingProfile,
        );
        if (pairMatch != null && pairMatch.incomingGainDb.abs() >= 0.1) {
          try {
            await (session as PlaybackAutomaticDjGainBackend).setAutomaticDjPairGains(
              activeGain: 1.0,
              standbyGain: pairMatch.incomingLinearGain,
            );
            unawaited(ResonateDiagnostics.recordDj(
              stage: 'media3_automatic_gain_match',
              outcome: 'applied',
              reason: 'profile_rms_pair_trim',
              songId: nextSong.id,
              extra: {
                'incomingGainDb': pairMatch.incomingGainDb,
                'incomingGain': pairMatch.incomingLinearGain,
                'outgoingRmsDbfs': preparation?.outgoingProfile?.dspAnalysis.rmsDb,
                'incomingRmsDbfs': preparation?.incomingProfile?.dspAnalysis.rmsDb,
                'incomingTruePeakDbfs': preparation?.incomingProfile?.dspAnalysis.truePeakDb,
              },
            ));
          } catch (error) {
            unawaited(ResonateDiagnostics.recordDj(
              stage: 'media3_automatic_gain_match',
              outcome: 'skipped',
              reason: error.toString(),
              songId: nextSong.id,
            ));
          }
        }
      }
      if (!targetOccurrenceIsCurrent() || !preloadMatchesTargetOccurrence()) {
        throw StateError(
          'Media3 transition target changed immediately before native fade start.',
        );
      }
      await session.crossfade(duration: Duration(milliseconds: durationMs));
      transitionFeedback.accept(transitionGeneration);
      unawaited(ResonateDiagnostics.recordDj(
        stage: 'media3_transition_execution',
        outcome: 'accepted',
        reason: 'native_crossfade_command_accepted',
        songId: nextSong.id,
        extra: transitionFeedback.toMap(),
      ));

      // Continuous phase correction is deliberately scoped to this owned
      // automatic Media3 fade. It samples the two physical deck snapshots and
      // makes only short, sub-1% standby-speed nudges. No seeks or active-deck
      // speed changes are issued by this controller.
      final beatSync = const DjBeatDriftCorrector();
      final outgoingProfile = preparation?.outgoingProfile;
      final incomingProfile = preparation?.incomingProfile;
      final outgoingBeatGrid = outgoingProfile?.beatGrid;
      final incomingBeatGrid = incomingProfile?.beatGrid;
      final outgoingBaseSpeed =
          (preparation?.activeSpeed ?? session.playbackSpeed)
              .clamp(0.5, 2.0).toDouble();
      final incomingBaseSpeed =
          (preparation?.standbySpeed ?? session.playbackSpeed)
              .clamp(0.5, 2.0).toDouble();
      var nextBeatSyncAt = DateTime.fromMillisecondsSinceEpoch(0);
      DateTime? correctionExpiresAt;
      var correctionApplied = false;

      Future<void> restoreBeatSyncSpeed() async {
        if (!correctionApplied || !stillOwnsTransition()) return;
        final live = _media3ShadowState;
        if (live == null ||
            live.activeDeckId != outgoingDeckId ||
            live.incomingMediaId != nextSong.id) {
          return;
        }
        try {
          await session.setDeckPlaybackSpeeds(
            activeSpeed: outgoingBaseSpeed,
            standbySpeed: incomingBaseSpeed,
          );
        } catch (error) {
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_beat_sync',
            outcome: 'restore_failed',
            reason: error.toString(),
            songId: nextSong.id,
          ));
          return;
        }
        if (!stillOwnsTransition()) return;
        correctionApplied = false;
        correctionExpiresAt = null;
      }

      Future<void> tickAutomaticBeatSync() async {
        if (repeatSelfHandoff ||
            outgoingBeatGrid == null ||
            incomingBeatGrid == null ||
            !outgoingBeatGrid.usable ||
            !incomingBeatGrid.usable ||
            outgoingBeatGrid.confidence < 0.55 ||
            incomingBeatGrid.confidence < 0.55 ||
            outgoingBeatGrid.beatMs.length < 3 ||
            incomingBeatGrid.beatMs.length < 3) {
          await restoreBeatSyncSpeed();
          return;
        }
        final now = DateTime.now();
        if (now.isBefore(nextBeatSyncAt)) {
          if (correctionExpiresAt != null &&
              !now.isBefore(correctionExpiresAt!)) {
            await restoreBeatSyncSpeed();
          }
          return;
        }
        nextBeatSyncAt = now.add(const Duration(milliseconds: 240));
        if (correctionExpiresAt != null &&
            !now.isBefore(correctionExpiresAt!)) {
          await restoreBeatSyncSpeed();
        }
        if (correctionApplied) return;

        final live = _media3ShadowState;
        if (live == null ||
            live.activeDeckId != outgoingDeckId ||
            live.incomingMediaId != nextSong.id ||
            live.crossfadeStatus != 'fading' ||
            live.crossfadeProgress <= 0.02 ||
            live.crossfadeProgress >= 0.94) {
          return;
        }
        final incomingDeckId = outgoingDeckId == 'A' ? 'B' : 'A';
        final outgoingDeck =
            outgoingDeckId == 'A' ? live.deckA : live.deckB;
        final incomingDeck =
            incomingDeckId == 'A' ? live.deckA : live.deckB;
        if (outgoingDeck == null ||
            incomingDeck == null ||
            !outgoingDeck.isPlaying ||
            !incomingDeck.isPlaying ||
            outgoingDeck.mediaId != outgoingSong.id ||
            incomingDeck.mediaId != nextSong.id) {
          return;
        }
        final outgoingSpeed = outgoingDeck.speed;
        final incomingSpeed = incomingDeck.speed;
        final driftMs = beatSync.phaseDriftMs(
          outgoingBeatMs: outgoingBeatGrid.beatMs,
          incomingBeatMs: incomingBeatGrid.beatMs,
          outgoingPositionMs: outgoingDeck.position.inMilliseconds,
          incomingPositionMs: incomingDeck.position.inMilliseconds,
          outgoingSpeed: outgoingSpeed,
          incomingSpeed: incomingSpeed,
        );
        if (driftMs == null) return;
        final bpm = incomingBeatGrid.bpm;
        if (bpm == null) return;
        final decision = beatSync.decide(
          driftMs: driftMs,
          bpm: bpm * incomingSpeed,
          baseSpeed: incomingBaseSpeed,
          maxCorrectionPercent: 0.6,
        );
        if (decision == null) return;
        if (!stillOwnsTransition()) return;
        try {
          await session.setDeckPlaybackSpeeds(
            activeSpeed: outgoingBaseSpeed,
            standbySpeed: decision.speed,
          );
        } catch (error) {
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_beat_sync',
            outcome: 'correction_rejected',
            reason: error.toString(),
            songId: nextSong.id,
          ));
          return;
        }
        if (!stillOwnsTransition()) return;
        correctionApplied = true;
        correctionExpiresAt =
            DateTime.now().add(Duration(milliseconds: decision.holdMs));
        unawaited(ResonateDiagnostics.recordDj(
          stage: 'media3_beat_sync',
          outcome: 'correction_applied',
          reason: decision.driftMs > 0 ? 'incoming_ahead' : 'incoming_behind',
          songId: nextSong.id,
          bpmB: bpm,
          extra: {
            'driftMs': decision.driftMs,
            'incomingSpeed': decision.speed,
            'baseIncomingSpeed': incomingBaseSpeed,
            'outgoingSpeed': outgoingBaseSpeed,
            'correctionHoldMs': decision.holdMs,
            'crossfadeProgress': live.crossfadeProgress,
            'outgoingDeckId': outgoingDeckId,
            'incomingDeckId': incomingDeckId,
          },
        ));
      }

      var fadeElapsedMs = 0;
      var activeElapsedMs = 0;
      var lastTick = DateTime.now();
      var lastAutomaticEqTick = DateTime.fromMillisecondsSinceEpoch(0);
      var lastAutomaticEqProgress = -1.0;
      var automaticEqAvailable = djActive && !repeatSelfHandoff;
      var automaticEqFailureRecorded = false;
      final incomingDeckId = outgoingDeckId == 'A' ? 'B' : 'A';
      final automaticFxPlan = DjAutomaticFxPlan.plan(
        transitionKind: preparation?.transitionKind,
        outgoing: preparation?.outgoingProfile,
        incoming: preparation?.incomingProfile,
        enabled: djActive && !repeatSelfHandoff,
      );
      final automaticFxFeedback = automaticFxPlan == null
          ? null
          : DjActionExecutionFeedback(
              actionId: 'automatic_fx:${outgoingSong.id}:${nextSong.id}:$transitionGeneration',
              generation: transitionGeneration,
            );
      if (automaticFxFeedback != null) {
        unawaited(ResonateDiagnostics.recordDj(
          stage: 'media3_automatic_dj_action',
          outcome: 'planned',
          reason: automaticFxPlan!.reason,
          songId: nextSong.id,
          extra: automaticFxFeedback.toMap(),
        ));
      }
      final automaticFxSession = session is PlaybackDjDeckSession
          ? session as PlaybackDjDeckSession
          : null;
      final automaticFxDeckId = automaticFxPlan?.onIncomingDeck == true
          ? incomingDeckId
          : outgoingDeckId;
      final automaticFxMediaId = automaticFxPlan?.onIncomingDeck == true
          ? nextSong.id
          : outgoingSong.id;
      var automaticFxApplied = false;
      var automaticFxFailed = false;
      var automaticFxFinished = false;

      Future<bool> clearAutomaticFx({bool recovered = false}) async {
        if (automaticFxPlan == null || !automaticFxApplied ||
            automaticFxSession == null) return false;
        try {
          await automaticFxSession.clearAutomaticDjFx(
            deckId: automaticFxDeckId,
            expectedMediaId: automaticFxMediaId,
          );
          automaticFxApplied = false;
          if (recovered) {
            automaticFxFeedback?.recover(
              transitionGeneration,
              'transition_ownership_or_lifecycle_changed',
            );
          }
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_automatic_dj_fx',
            outcome: recovered ? 'recovered_and_cleared' : 'cleared',
            reason: automaticFxPlan.reason,
            songId: nextSong.id,
            extra: {
              'deckId': automaticFxDeckId,
              'mode': automaticFxPlan.mode,
              if (automaticFxFeedback != null) ...automaticFxFeedback.toMap(),
            },
          ));
          return true;
        } catch (error) {
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_automatic_dj_fx',
            outcome: 'cleanup_failed',
            reason: error.toString(),
            songId: nextSong.id,
            extra: {'deckId': automaticFxDeckId, 'mode': automaticFxPlan.mode},
          ));
          return false;
        }
      }

      Future<void> tickAutomaticFx(double progress) async {
        final plan = automaticFxPlan;
        if (plan == null || automaticFxFailed || automaticFxFinished ||
            automaticFxSession == null || !stillOwnsTransition()) return;
        if (progress >= plan.endProgress) {
          // Close the window permanently even if clearing needs a retry; do
          // not re-arm the effect on the next polling tick near fade completion.
          automaticFxFinished = true;
          if (automaticFxApplied) {
            final cleared = await clearAutomaticFx();
            if (cleared) {
              automaticFxFeedback?.complete(transitionGeneration);
            } else {
              automaticFxFeedback?.noteRecoveryFailure(
                transitionGeneration,
                'effect_window_ended_but_native_clear_failed',
              );
            }
          } else {
            automaticFxFeedback?.cancel(
              transitionGeneration,
              'effect_window_passed_before_native_deck_was_ready',
            );
          }
          if (automaticFxFeedback != null) {
            unawaited(ResonateDiagnostics.recordDj(
              stage: 'media3_automatic_dj_action',
              outcome: automaticFxFeedback.status.name,
              reason: automaticFxFeedback.reason ?? plan.reason,
              songId: nextSong.id,
              extra: automaticFxFeedback.toMap(),
            ));
          }
          return;
        }
        if (automaticFxApplied) {
          if (progress >= plan.startProgress && progress < plan.endProgress) {
            automaticFxFeedback?.observeProgress(transitionGeneration,
                ((progress - plan.startProgress) /
                    (plan.endProgress - plan.startProgress))
                    .clamp(0.0, 1.0)
                    .toDouble());
          }
          return;
        }
        if (progress < plan.startProgress ||
            session.crossfadeStatus != 'fading') return;
        final live = _media3ShadowState;
        if (live == null ||
            live.activeDeckId != outgoingDeckId ||
            live.incomingMediaId != nextSong.id ||
            live.crossfadeStatus != 'fading') return;
        final deck = automaticFxDeckId == 'A' ? live.deckA : live.deckB;
        if (deck == null || !deck.isPlaying || deck.mediaId != automaticFxMediaId) {
          return;
        }
        try {
          await automaticFxSession.setAutomaticDjFx(
            deckId: automaticFxDeckId,
            expectedMediaId: automaticFxMediaId,
            mode: plan.mode,
            wet: plan.wet,
            feedback: plan.feedback,
            delayMs: plan.delayMs,
            rateHz: plan.rateHz,
          );
          // Mark immediately after native acceptance so a revoked lease still
          // runs the identity-checked cleanup instead of leaving FX latched.
          automaticFxApplied = true;
          automaticFxFeedback?.accept(transitionGeneration);
          automaticFxFeedback?.observeProgress(
            transitionGeneration,
            ((progress - plan.startProgress) /
                (plan.endProgress - plan.startProgress))
                .clamp(0.0, 1.0)
                .toDouble(),
          );
          if (!stillOwnsTransition()) {
            await clearAutomaticFx(recovered: true);
            return;
          }
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_automatic_dj_fx',
            outcome: 'applied',
            reason: plan.reason,
            songId: nextSong.id,
            extra: {
              'deckId': automaticFxDeckId,
              'mediaId': automaticFxMediaId,
              'mode': plan.mode,
              'progress': progress,
              'wet': plan.wet,
              'feedback': plan.feedback,
              'delayMs': plan.delayMs,
              'rateHz': plan.rateHz,
            },
          ));
        } catch (error) {
          automaticFxFailed = true;
          automaticFxFeedback?.reject(transitionGeneration, error.toString());
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_automatic_dj_fx',
            outcome: 'skipped',
            reason: error.toString(),
            songId: nextSong.id,
            extra: {'deckId': automaticFxDeckId, 'mode': plan.mode},
          ));
        }
      }

      Future<void> applyAutomaticEqBlend(double progress) async {
        if (!automaticEqAvailable) return;
        final amount = preparation?.incomingBassDuckAmount;
        final duckDb = amount != null && amount > 0.0 && amount < 1.0
            ? (20 * math.log(1 - amount) / math.ln10).clamp(-6.0, -1.0).toDouble()
            : -1.2;
        final blend = DjAutomaticEqBlend.plan(
          progress: progress.clamp(0.0, 1.0).toDouble(),
          incomingBassDuckDb: duckDb,
        );
        if (blend == null) return;
        try {
          await session.setDeckEqOverlay(
            deck: 'active',
            centersHz: DjAutomaticEqBlend.centersHz,
            gainsDb: blend.outgoingGainsDb,
          );
          await session.setDeckEqOverlay(
            deck: 'standby',
            centersHz: DjAutomaticEqBlend.centersHz,
            gainsDb: blend.incomingGainsDb,
          );
          lastAutomaticEqProgress = progress;
          lastAutomaticEqTick = DateTime.now();
        } catch (error) {
          automaticEqAvailable = false;
          if (!automaticEqFailureRecorded) {
            automaticEqFailureRecorded = true;
            unawaited(ResonateDiagnostics.recordDj(
              stage: 'media3_automatic_eq',
              outcome: 'skipped',
              reason: error.toString(),
              songId: nextSong.id,
            ));
          }
        }
      }

      Future<void> clearAutomaticEqBlend() async {
        if (!automaticEqAvailable && !automaticEqFailureRecorded) return;
        for (final deck in const ['active', 'standby']) {
          try {
            await session.clearDeckEqOverlay(deck: deck);
          } catch (error) {
            unawaited(ResonateDiagnostics.recordDj(
              stage: 'media3_automatic_eq',
              outcome: 'cleanup_failed',
              reason: '$deck: $error',
              songId: nextSong.id,
            ));
          }
        }
        automaticEqAvailable = false;
      }
      Future<void> clearAutomaticTransitionEffects() async {
        await clearAutomaticEqBlend();
        final cleared = await clearAutomaticFx(recovered: true);
        if (cleared && automaticFxFeedback != null) {
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_automatic_dj_action',
            outcome: automaticFxFeedback.status.name,
            reason: automaticFxFeedback.reason ?? 'transition_cleanup',
            songId: nextSong.id,
            extra: automaticFxFeedback.toMap(),
          ));
        } else if (automaticFxFeedback != null &&
            !automaticFxFeedback.isTerminal &&
            !automaticFxApplied) {
          automaticFxFeedback.cancel(
            transitionGeneration,
            'transition_ended_before_effect_window',
          );
        }
      }

      while (!_crossfadeRuntime.acknowledgesNativePromotion(
        crossfadeStatus: session.crossfadeStatus,
        activeDeckId: _media3ShadowState?.activeDeckId ?? outgoingDeckId,
        outgoingDeckId: outgoingDeckId,
        currentSongId: session.currentSong?.id,
        currentPath: session.currentSong?.filePath,
        currentQueueIndex: session.queueIndex ?? -1,
        incomingSongId: nextSong.id,
        incomingPath: nextSong.filePath,
        incomingQueueIndex: nextIndex,
      )) {
        await Future<void>.delayed(const Duration(milliseconds: 36));
        // Native completion can publish the incoming media identity before
        // the provider's physical-deck snapshot catches up. Once the exact
        // incoming occurrence is visible in the completed native session,
        // keep waiting for deck ownership acknowledgement instead of
        // misclassifying that short publication window as a queue edit.
        final incomingOccurrencePublished =
            session.crossfadeStatus == 'completed' &&
            session.currentSong?.id == nextSong.id &&
            session.currentSong?.filePath.trim() == nextSong.filePath.trim() &&
            session.queueIndex == nextIndex;
        if (!targetOccurrenceIsCurrent() && !incomingOccurrencePublished) {
          throw StateError(
            'Media3 transition target occurrence changed during native fade.',
          );
        }
        final liveOwnership = _media3ShadowState;
        final incomingStandbyFailed =
            session.crossfadeStatus == 'incoming_error';
        if (session.crossfadeStatus != 'completed' &&
            liveOwnership != null &&
            (liveOwnership.activeDeckId != outgoingDeckId ||
                (!incomingStandbyFailed &&
                    liveOwnership.incomingMediaId != nextSong.id))) {
          throw StateError(
            'Media3 physical deck ownership changed during native fade.',
          );
        }
        if (session.crossfadeStatus == 'incoming_error') {
          throw StateError('Media3 standby deck failed while starting the DJ transition.');
        }
        if (session.crossfadeStatus == 'cancelled' && stillOwnsTransition()) {
          throw StateError('Media3 crossfade was cancelled before deck promotion.');
        }
        final now = DateTime.now();
        final tickDeltaMs = now.difference(lastTick).inMilliseconds;
        if (session.isPlaying) {
          // This is only a stall watchdog. It must not drive the fade or FX
          // timeline because the incoming native decoder can buffer alone.
          activeElapsedMs += tickDeltaMs;
        }
        lastTick = now;
        if (session.crossfadeStatus == 'fading') {
          final nativeProgress =
              (_media3ShadowState?.crossfadeProgress ?? 0.0)
                  .clamp(0.0, 1.0)
                  .toDouble();
          transitionFeedback.observeProgress(
            transitionGeneration,
            nativeProgress,
          );
          fadeElapsedMs = _crossfadeRuntime.elapsedMillisecondsForNativeProgress(
            progress: nativeProgress,
            durationMs: durationMs,
          );
        } else if (session.crossfadeStatus == 'completed') {
          transitionFeedback.observeProgress(transitionGeneration, 1.0);
          fadeElapsedMs = durationMs;
        } else {
          // Preparing/starting/paused transitions have not consumed native
          // fade time yet. Resume and buffering are reflected by native progress.
          fadeElapsedMs = 0;
        }
        if (!stillOwnsTransition()) {
          await clearAutomaticTransitionEffects();
          return;
        }
        await tickAutomaticBeatSync();
        if (!stillOwnsTransition()) {
          await clearAutomaticTransitionEffects();
          return;
        }
        final automaticEqProgress =
            (fadeElapsedMs / durationMs).clamp(0.0, 1.0).toDouble();
        if (automaticEqAvailable &&
            session.crossfadeStatus == 'fading' &&
            (lastAutomaticEqProgress < 0.0 ||
                (automaticEqProgress - lastAutomaticEqProgress).abs() >= 0.015) &&
            now.difference(lastAutomaticEqTick) >= const Duration(milliseconds: 110)) {
          await applyAutomaticEqBlend(automaticEqProgress);
          if (!stillOwnsTransition()) {
            await clearAutomaticTransitionEffects();
            return;
          }
        }
        await tickAutomaticFx(automaticEqProgress);
        if (!stillOwnsTransition()) {
          await clearAutomaticTransitionEffects();
          return;
        }
        if (_djSfxEngaged) {
          await _tickDjClubFxSweep(
            (fadeElapsedMs / durationMs).clamp(0.0, 1.0).toDouble(),
          );
        }
        if (activeElapsedMs > durationMs + 8000) {
          throw TimeoutException('Media3 native crossfade did not promote the incoming deck.');
        }
      }
      // The terminal native status plus physical deck change and exact queue
      // occurrence above form the promotion acknowledgement. Capture the live
      // incoming position; all recovery below is deliberately transport-neutral.
      if (!stillOwnsTransition()) {
        await clearAutomaticTransitionEffects();
        return;
      }
      incomingPositionAtPromotion = session.position;
      // Remember which physical deck just lost canonical ownership. A delayed
      // STATE_ENDED snapshot from it must not be attributed to the same track
      // after Repeat One has promoted its second copy on the opposite deck.
      _lastRetiredCrossfadeDeckId = outgoingDeckId;
      _lastRetiredCrossfadeSongId = outgoingSong.id;
      transitionFeedback.complete(transitionGeneration);
      unawaited(ResonateDiagnostics.recordDj(
        stage: 'media3_transition_execution',
        outcome: transitionFeedback.status.name,
        reason: 'native_promotion_acknowledged',
        songId: nextSong.id,
        extra: {
          ...transitionFeedback.toMap(),
          'nativeProgress': _media3ShadowState?.crossfadeProgress,
          'nativeStatus': session.crossfadeStatus,
          'incomingPositionMs': incomingPositionAtPromotion.inMilliseconds,
        },
      ));

      // Both logical roles are cleared: after promotion the role-to-physical-
      // deck mapping has swapped, but clearing both removes only this temporary
      // transition layer and preserves persistent Player/DJ EQ.
      await clearAutomaticTransitionEffects();
      if (!stillOwnsTransition()) return;
      await session.setDeckPlaybackSpeeds(
        activeSpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
        standbySpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
      );
      if (!stillOwnsTransition()) return;
      // Recompose from the latest user/settings state after native ownership
      // transfers. Do not restore the transition's earlier gain snapshot.
      await _applyActiveMasterVolume();
      if (!stillOwnsTransition()) return;
      await _restoreDjTransitionSfx();
      if (!stillOwnsTransition()) return;
      // The polling loop can observe promotion before the Flutter state stream
      // delivers its media-item transition. Finalize the outgoing history row
      // explicitly here and start the incoming row after reconciling its position.
      // expectedSongId makes this idempotent if the state stream got there first.
      if (repeatSelfHandoff) {
        // The outgoing and incoming IDs are identical for Repeat One, so
        // serialize history boundaries to prevent a delayed close from
        // accidentally closing the newly-created replay event.
        await _finishHistoryEvent(
          finalPositionMs: _historySession.positionMs,
          expectedSongId: outgoingSong.id,
        );
        if (!stillOwnsTransition()) return;
      } else {
        unawaited(_finishHistoryEvent(
          finalPositionMs: _historySession.positionMs,
          expectedSongId: outgoingSong.id,
        ));
      }
      _preloadedNextSongId = null;
      _media3DjTransitionPreparation = null;
      _crossfadeRuntime.clearDeferredTransition();
      _repeatSelfHandoffArmed = false;
      _repeatSelfHandoffInFlight = false;
      _repeatSelfFadeExecuting = false;
      _repeatSelfTargetSongId = null;
      _repeatSelfDjPreparation = null;
      _repeatSelfDjPreloadInFlight = false;
      _lastCompletionSongId = null;
      _crossfadeInProgress = false;
      _automaticCrossfadeInFlight = false;
      _transitionArmedAt = null;
      _reconcileMedia3ProviderSession();
      // The shared Media3 master gain now belongs to the promoted track. Apply
      // its cached leveling trim only after the native deck handoff commits.
      await _refreshTrackLevelingFor(nextSong);
      if (repeatSelfHandoff) {
        await _startHistoryEvent(nextSong);
      } else {
        unawaited(_startHistoryEvent(nextSong));
      }

      notifyListeners();
      await ResonateDiagnostics.record('transition_committed', {
        'engine': 'media3',
        'outgoingSongId': outgoingSong.id,
        'incomingSongId': nextSong.id,
        'outgoingQueueIndex': outgoingIndex,
        'incomingQueueIndex': nextIndex,
        'queueIndex': _queueIndex,
        'queueLength': _queue.length,
        'positionMs': session.position.inMilliseconds,
        'playing': session.isPlaying,
        'transitionGeneration': transitionGeneration,
        'transportEpoch': transportEpoch,
        'crossfadeStatus': session.crossfadeStatus,
      });
      await ResonateDiagnostics.record('media3_crossfade_committed', {
        'outgoingSongId': outgoingSong.id,
        'outgoingQueueIndex': outgoingIndex,
        'incomingSongId': nextSong.id,
        'incomingQueueIndex': nextIndex,
        'queueIndex': _queueIndex,
        'positionMs': session.position.inMilliseconds,
        'playing': session.isPlaying,
      });
      // Only announce a handoff after Media3 has promoted and committed the
      // incoming track. Use the shared event-aware selector so Media3 and the
      // regular crossfade path rotate through the same suitable success cues.
      if (!repeatSelfHandoff) {
        unawaited(VoiceCueService.instance.speakForEvent(
        eventType: 'transition_outro_intro',
        origin: VoiceCueOrigin.playerAuto,
        eventId: 'media3_auto_crossfade_${transitionGeneration}_${nextSong.id}',
        semanticGroup: 'transition_feedback',
        fallbackCueId: 'dj_transition_performance.voice_dj_nice_transition',
        confirmed: true,
        ));
      }
    } catch (error) {
      if (transitionFeedback.status == DjActionExecutionStatus.planned) {
        // A bridge can throw after the native service has already accepted the
        // command. Reconcile native ownership before classifying it as rejected.
        if (CrossfadeRuntime.nativeTransitionOwnsDecks(
          session.crossfadeStatus,
        )) {
          transitionFeedback.accept(transitionGeneration);
          transitionFeedback.noteRecoveryFailure(
            transitionGeneration,
            'native_transition_started_before_bridge_error: $error',
          );
        } else {
          transitionFeedback.reject(
            transitionGeneration,
            'native_crossfade_not_accepted: $error',
          );
        }
      } else {
        transitionFeedback.noteRecoveryFailure(
          transitionGeneration,
          'native_transition_interrupted: $error',
        );
      }
      unawaited(ResonateDiagnostics.recordDj(
        stage: 'media3_transition_execution',
        outcome: transitionFeedback.status.name,
        reason: transitionFeedback.reason ?? error.toString(),
        songId: nextSong.id,
        extra: {
          ...transitionFeedback.toMap(),
          'nativeStatus': session.crossfadeStatus,
          'nativeProgress': _media3ShadowState?.crossfadeProgress,
        },
      ));
      await ResonateDiagnostics.record('transition_failed', {
        'engine': 'media3',
        'outgoingSongId': outgoingSong.id,
        'incomingSongId': nextSong.id,
        'outgoingQueueIndex': outgoingIndex,
        'incomingQueueIndex': nextIndex,
        'queueIndex': _queueIndex,
        'queueLength': _queue.length,
        'transitionGeneration': transitionGeneration,
        'currentGeneration': _automaticTransitionGeneration,
        'transportEpoch': transportEpoch,
        'currentTransportEpoch': _userTransportEpoch,
        'crossfadeStatus': session.crossfadeStatus,
        'currentMediaId': session.currentSong?.id,
        'currentPositionMs': session.position.inMilliseconds,
        'playing': session.isPlaying,
        'error': error.toString(),
      });
      var recoveryCleanupFailed = false;
      if (stillOwnsTransition()) {
        final incomingIdentityMatches =
            session.currentSong?.id == nextSong.id &&
            session.currentSong?.filePath.trim() == nextSong.filePath.trim() &&
            session.queueIndex == nextIndex;
        // For Repeat One, outgoing and incoming identities are deliberately
        // identical. A matching media ID/index therefore cannot prove deck
        // promotion; require Media3's terminal completion acknowledgement.
        // Distinct queue occurrences can still be recognized from the
        // authoritative incoming identity before the terminal status arrives.
        final incomingAlreadyPromoted = incomingIdentityMatches &&
            (session.crossfadeStatus == 'completed' ||
                outgoingSong.id != nextSong.id ||
                outgoingIndex != nextIndex ||
                outgoingSong.filePath.trim() != nextSong.filePath.trim());
        var recoveryStage = incomingAlreadyPromoted
            ? 'recover_promoted_deck'
            : 'cancel_unpromoted_transition';
        Future<void> bestEffortCleanup(
          String stage,
          Future<void> Function() action,
        ) async {
          recoveryStage = stage;
          try {
            await action();
          } catch (cleanupError) {
            recoveryCleanupFailed = true;
            await ResonateDiagnostics.record('media3_crossfade_cleanup_failed', {
              'stage': stage,
              'outgoingSongId': outgoingSong.id,
              'outgoingQueueIndex': outgoingIndex,
              'incomingSongId': nextSong.id,
              'incomingQueueIndex': nextIndex,
              'error': cleanupError.toString(),
            });
          }
        }

        try {
          // A completed native promotion is irreversible here: never reload
          // its queue item, because that would restart an already-playing track.
          // Before promotion, cancel only the standby transition and leave the
          // outgoing active decoder and its current position untouched.
          final liveOwnership = _media3ShadowState;
          // Some session implementations do not publish a shadow-deck
          // snapshot (notably while reporting a standby decode failure).
          // A missing snapshot is not evidence of changed ownership: the
          // generation-bound transition lease and exact queue occurrence
          // checks above remain authoritative. When a snapshot is available,
          // however, it must match before cleanup may touch either deck.
          final incomingStandbyFailed =
              session.crossfadeStatus == 'incoming_error';
          final nativeDecksStillMatchTarget = incomingAlreadyPromoted ||
              liveOwnership == null ||
              (liveOwnership.activeDeckId == outgoingDeckId &&
                  (incomingStandbyFailed ||
                      liveOwnership.incomingMediaId == nextSong.id));
          if (!nativeDecksStillMatchTarget) {
            await ResonateDiagnostics.record('media3_crossfade_recovery_aborted', {
              'stage': recoveryStage,
              'reason': 'native_deck_ownership_changed',
              'outgoingSongId': outgoingSong.id,
              'incomingSongId': nextSong.id,
              'activeDeckId': liveOwnership?.activeDeckId,
              'incomingMediaId': liveOwnership?.incomingMediaId,
              'nativeStatus': session.crossfadeStatus,
            });
            return;
          }
          if (!incomingAlreadyPromoted) {
            await bestEffortCleanup(
              'cancel_crossfade',
              () => session.cancelCrossfade(),
            );
          }
          if (!stillOwnsTransition()) {
            await ResonateDiagnostics.record('media3_crossfade_recovery_aborted', {
              'stage': recoveryStage,
              'reason': 'transport_or_pause_took_ownership',
              'outgoingSongId': outgoingSong.id,
              'incomingSongId': nextSong.id,
            });
            return;
          }

          await bestEffortCleanup(
            'clear_transition_eq_overlays',
            () async {
              await session.clearDeckEqOverlay(deck: 'active');
              await session.clearDeckEqOverlay(deck: 'standby');
            },
          );
          if (!stillOwnsTransition()) {
            await ResonateDiagnostics.record('media3_crossfade_recovery_aborted', {
              'stage': recoveryStage,
              'reason': 'transport_or_pause_took_ownership',
              'outgoingSongId': outgoingSong.id,
              'incomingSongId': nextSong.id,
            });
            return;
          }

          await bestEffortCleanup(
            'reset_deck_speeds',
            () => session.setDeckPlaybackSpeeds(
              activeSpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
              standbySpeed: session.playbackSpeed.clamp(0.5, 2.0).toDouble(),
            ),
          );
          if (!stillOwnsTransition()) {
            await ResonateDiagnostics.record('media3_crossfade_recovery_aborted', {
              'stage': recoveryStage,
              'reason': 'transport_or_pause_took_ownership',
              'outgoingSongId': outgoingSong.id,
              'incomingSongId': nextSong.id,
            });
            return;
          }

          if (incomingAlreadyPromoted) {
            await bestEffortCleanup(
              'restore_composed_gain',
              () => _applyActiveMasterVolume(),
            );
          }
          if (!stillOwnsTransition()) {
            await ResonateDiagnostics.record('media3_crossfade_recovery_aborted', {
              'stage': recoveryStage,
              'reason': 'transport_or_pause_took_ownership',
              'outgoingSongId': outgoingSong.id,
              'incomingSongId': nextSong.id,
            });
            return;
          }

          await bestEffortCleanup(
            'restore_dj_effects',
            () => _restoreDjTransitionSfx(),
          );
          if (!stillOwnsTransition()) {
            await ResonateDiagnostics.record('media3_crossfade_recovery_aborted', {
              'stage': recoveryStage,
              'reason': 'transport_or_pause_took_ownership',
              'outgoingSongId': outgoingSong.id,
              'incomingSongId': nextSong.id,
            });
            return;
          }

          if (incomingAlreadyPromoted) {
            // Promotion is authoritative. Reconcile the current native
            // position and finalize history without loading or playing again.
            if (repeatSelfHandoff) {
              await _finishHistoryEvent(
                finalPositionMs: _historySession.positionMs,
                expectedSongId: outgoingSong.id,
              );
            } else {
              unawaited(_finishHistoryEvent(
                finalPositionMs: _historySession.positionMs,
                expectedSongId: outgoingSong.id,
              ));
            }
            _reconcileMedia3ProviderSession();
            _preloadedNextSongId = null;
            _media3DjTransitionPreparation = null;
            _crossfadeRuntime.clearDeferredTransition();
            _repeatSelfDjPreparation = null;
            _repeatSelfDjPreloadInFlight = false;
            _lastCompletionSongId = null;
            _crossfadeInProgress = false;
            _automaticCrossfadeInFlight = false;
            _transitionArmedAt = null;
            await _refreshTrackLevelingFor(nextSong);
            if (repeatSelfHandoff) {
              await _startHistoryEvent(nextSong);
            } else {
              unawaited(_startHistoryEvent(nextSong));
            }

            notifyListeners();
            await ResonateDiagnostics.record('transition_recovered', {
              'engine': 'media3',
              'recovery': 'native_promotion_already_committed',
              'outgoingSongId': outgoingSong.id,
              'incomingSongId': nextSong.id,
              'queueIndex': _queueIndex,
              'queueLength': _queue.length,
              'positionMs': session.position.inMilliseconds,
              'playing': session.isPlaying,
              'transitionGeneration': transitionGeneration,
              'transportEpoch': transportEpoch,
              'error': error.toString(),
            });
            await ResonateDiagnostics.record('media3_crossfade_recovered_after_promotion', {
              'outgoingSongId': outgoingSong.id,
              'outgoingQueueIndex': outgoingIndex,
              'incomingSongId': nextSong.id,
              'incomingQueueIndex': nextIndex,
              'positionMs': session.position.inMilliseconds,
              'positionAtNativePromotionMs': incomingPositionAtPromotion?.inMilliseconds,
              'incomingPositionPreserved': incomingPositionAtPromotion == null
                  ? null
                  : session.position.inMilliseconds >=
                      incomingPositionAtPromotion.inMilliseconds - 100,
              'playing': session.isPlaying,
              'error': error.toString(),
            });
          } else {
            // Do not load the next queue entry or call play() here. The active
            // outgoing deck remains canonical; Media3's normal queue completion
            // is the only authority allowed to advance after a failed fade.
            final outgoingStillActive =
                session.currentSong?.id == outgoingSong.id &&
                session.currentSong?.filePath.trim() ==
                    outgoingSong.filePath.trim() &&
                session.queueIndex == outgoingIndex;
            if (targetOccurrenceIsCurrent()) {
              _crossfadeRuntime.deferTransition(
                outgoingSongId: outgoingSong.id,
                outgoingQueueIndex: outgoingIndex,
                outgoingPath: outgoingSong.filePath.trim(),
                incomingSongId: nextSong.id,
                incomingQueueIndex: nextIndex,
                incomingPath: nextSong.filePath.trim(),
              );
            } else {
              _crossfadeRuntime.clearDeferredTransition();
              await ResonateDiagnostics.record(
                'media3_crossfade_stale_target_not_deferred',
                {
                  'outgoingSongId': outgoingSong.id,
                  'outgoingQueueIndex': outgoingIndex,
                  'incomingSongId': nextSong.id,
                  'incomingQueueIndex': nextIndex,
                  'currentQueueIndex': _queueIndex,
                  'currentTargetSongId': _crossfadeTargetSong?.id,
                  'currentTargetIndex': _crossfadeTargetIndex,
                  'reason': 'queue_occurrence_changed_before_recovery',
                },
              );
            }
            _preloadedNextSongId = null;
            _media3DjTransitionPreparation = null;
            _crossfadeInProgress = false;
            _automaticCrossfadeInFlight = false;
            _transitionArmedAt = null;
            _reconcileMedia3ProviderSession();
            await ResonateDiagnostics.record('media3_crossfade_deferred_to_gapless', {
              'outgoingSongId': outgoingSong.id,
              'outgoingQueueIndex': outgoingIndex,
              'incomingSongId': nextSong.id,
              'incomingQueueIndex': nextIndex,
              'outgoingStillActive': outgoingStillActive,
              'outgoingPositionMs': session.position.inMilliseconds,
              'outgoingPlaying': session.isPlaying,
              'nativeStatus': session.crossfadeStatus,
              'reason': 'transition_failed_before_promotion',
              'error': error.toString(),
            });
          }
        } catch (recoveryError) {
          transitionFeedback.noteRecoveryFailure(
            transitionGeneration,
            'transition_recovery_failed: $recoveryError',
          );
          await ResonateDiagnostics.record('media3_crossfade_failed', {
            'outgoingSongId': outgoingSong.id,
            'outgoingQueueIndex': outgoingIndex,
            'incomingSongId': nextSong.id,
            'incomingQueueIndex': nextIndex,
            'error': error.toString(),
            'recoveryStage': recoveryStage,
            'recoveryError': recoveryError.toString(),
          });
        }
        if (!transitionFeedback.isTerminal &&
            stillOwnsTransition()) {
          if (recoveryCleanupFailed) {
            transitionFeedback.noteRecoveryFailure(
              transitionGeneration,
              'transition_reconciled_with_cleanup_failures',
            );
          } else {
            transitionFeedback.recover(
              transitionGeneration,
              'transition_reconciled_after_interruption',
            );
          }
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_transition_execution',
            outcome: transitionFeedback.status.name,
            reason: transitionFeedback.reason ?? 'recovered',
            songId: nextSong.id,
            extra: {
              ...transitionFeedback.toMap(),
              'cleanupFailed': recoveryCleanupFailed,
            },
          ));
        }
      }
      if (transitionGeneration == _automaticTransitionGeneration &&
          transportEpoch == _userTransportEpoch) {
        _repeatSelfHandoffArmed = false;
        _repeatSelfHandoffInFlight = false;
        _repeatSelfFadeExecuting = false;
        _repeatSelfTargetSongId = null;
        _preloadedNextSongId = null;
        _media3DjTransitionPreparation = null;
        await _restoreDjTransitionSfx();
      }
    } finally {
      if (!transitionFeedback.isTerminal) {
        transitionFeedback.cancel(
          transitionGeneration,
          'transition_ownership_ended_before_terminal_acknowledgement',
        );
        unawaited(ResonateDiagnostics.recordDj(
          stage: 'media3_transition_execution',
          outcome: transitionFeedback.status.name,
          reason: transitionFeedback.reason ?? 'cancelled',
          songId: nextSong.id,
          extra: transitionFeedback.toMap(),
        ));
      }
      // Last-resort identity-bound cleanup covers exceptions and early exits.
      // Native validation prevents an old transition from clearing FX on a
      // replacement track loaded into either physical deck.
      final cleanupSession = session is PlaybackDjDeckSession
          ? session as PlaybackDjDeckSession
          : null;
      final incomingPhysicalDeckId = outgoingDeckId == 'A' ? 'B' : 'A';
      for (final target in <String, String>{
        outgoingDeckId: outgoingSong.id,
        incomingPhysicalDeckId: nextSong.id,
      }.entries) {
        try {
          if (cleanupSession == null) continue;
          await cleanupSession.clearAutomaticDjFx(
            deckId: target.key,
            expectedMediaId: target.value,
          );
        } catch (cleanupError) {
          unawaited(ResonateDiagnostics.recordDj(
            stage: 'media3_automatic_dj_fx',
            outcome: 'final_cleanup_failed',
            reason: cleanupError.toString(),
            songId: nextSong.id,
            extra: {'deckId': target.key, 'mediaId': target.value},
          ));
        }
      }
      if (transitionGeneration == _automaticTransitionGeneration) {
        _repeatSelfHandoffArmed = false;
        _repeatSelfHandoffInFlight = false;
        _repeatSelfFadeExecuting = false;
        _repeatSelfTargetSongId = null;
        _crossfadeInProgress = false;
        _automaticCrossfadeInFlight = false;
        _transitionArmedAt = null;
        if (repeatSelfHandoff && _media3ProviderSessionActive) {
          try {
            await _repeatModeCommandTail.catchError((Object _) {});
            await session.setRepeatMode(switch (_repeatMode) {
              PlaybackRepeatMode.one => PlaybackQueueRepeatMode.one,
              PlaybackRepeatMode.all => PlaybackQueueRepeatMode.all,
              PlaybackRepeatMode.off => PlaybackQueueRepeatMode.off,
            });
          } catch (_) {}
        }
        _lastDjIncomingBeatMs = const <int>[];
        _lastDjIncomingBpm = null;
      }
      await controlLease.release();
      _drainPendingMedia3Completion();
    }
  }

  Future<void> _syncMedia3ProviderQueue() async {
    if (_media3ProviderSession == null) return;
    final session = (await _ensureMedia3ProviderSessionActive())!;
    await session.synchronizeQueue(_queue);
    await session.setShuffleMode(effectiveShuffleEnabled);
    await session.setRepeatMode(switch (_repeatMode) {
      PlaybackRepeatMode.one => PlaybackQueueRepeatMode.one,
      PlaybackRepeatMode.all => PlaybackQueueRepeatMode.all,
      PlaybackRepeatMode.off => PlaybackQueueRepeatMode.off,
    });
  }

  Future<bool> _playSongOnMedia3ProviderSession(
    Song song, {
    List<Song>? queue,
    required int startIndex,
    required bool resume,
    required int intentToken,
  }) async {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) return false;
    if (await _isCommunicationActive()) {
      _userWantsPlaying = false;
      isPlaying = false;

      notifyListeners();
      return false;
    }
    final requested = queue != null && queue.isNotEmpty
        ? List<Song>.of(queue)
        : <Song>[song];
    final normalized = requested
        .where((item) => item.filePath.trim().isNotEmpty)
        .toList(growable: false);
    if (normalized.isEmpty) return false;

    // Preserve the requested queue occurrence, not merely the first matching
    // song ID. Playlists may legitimately contain the same media more than
    // once, and filtering unplayable entries changes the native queue index.
    int? requestedPlayableIndex;
    if (startIndex >= 0 &&
        startIndex < requested.length &&
        requested[startIndex].id == song.id &&
        requested[startIndex].filePath.trim() == song.filePath.trim() &&
        requested[startIndex].filePath.trim().isNotEmpty) {
      requestedPlayableIndex = requested
          .take(startIndex)
          .where((item) => item.filePath.trim().isNotEmpty)
          .length;
    }
    final matchingOccurrences = <int>[
      for (var i = 0; i < normalized.length; i++)
        if (normalized[i].id == song.id &&
            normalized[i].filePath.trim() == song.filePath.trim())
          i,
    ];
    final resolvedIndex = requestedPlayableIndex ??
        (matchingOccurrences.length == 1 ? matchingOccurrences.single : -1);
    if (resolvedIndex < 0 || resolvedIndex >= normalized.length) {
      await ResonateDiagnostics.record('media3_provider_play_rejected', {
        'songId': song.id,
        'requestedIndex': startIndex,
        'reason': 'ambiguous_queue_occurrence',
      });
      return false;
    }
    final selected = normalized[resolvedIndex];
    // Media3 is the production path, so resolve its per-track RMS trim here
    // rather than relying on the legacy playSong finalizer. The selected track
    // must have its own gain before the first audible PCM block.
    var selectedTrackLevel = 1.0;
    if (_audioLevelingEnabled) {
      final cachedLevel = await _loudnessService.getCached(selected);
      if (!_playbackIntentGate.isCurrent(intentToken)) return false;
      if (cachedLevel != null &&
          (cachedLevel.targetRmsDbfs - _audioLevelingTargetRmsDbfs).abs() < 0.001) {
        final safeGainDb = cachedLevel.gainDb.clamp(-12.0, 0.0).toDouble();
        selectedTrackLevel = math.pow(10.0, safeGainDb / 20.0).toDouble();
      }
    }
    final nextQueue = effectiveShuffleEnabled && normalized.length > 1
        ? <Song>[
            selected,
            ...(<Song>[...normalized]..removeAt(resolvedIndex)..shuffle(math.Random())),
          ]
        : normalized;
    final nextIndex = effectiveShuffleEnabled && normalized.length > 1
        ? 0
        : resolvedIndex;

    _loadingSource = true;
    _userWantsPlaying = true;
    _media3PendingSelectionSongId = selected.id;
    _media3PendingSelectionPath = selected.filePath.trim();
    _media3PendingSelectionQueueIndex = nextIndex;
    _queue = nextQueue;
    _queueIndex = nextIndex;
    _trackLevelingScale = selectedTrackLevel;
    _eqPreampScale =
        (_eqPreampUserScale * selectedTrackLevel).clamp(0.0, 1.0).toDouble();
    try {
      await session.setAudioFocusHandling(true);
      await session.loadQueue(nextQueue, startIndex: nextIndex);
      await session.setRepeatMode(switch (_repeatMode) {
        PlaybackRepeatMode.one => PlaybackQueueRepeatMode.one,
        PlaybackRepeatMode.all => PlaybackQueueRepeatMode.all,
        PlaybackRepeatMode.off => PlaybackQueueRepeatMode.off,
      });
      await session.setShuffleMode(effectiveShuffleEnabled);
      await session.setVolume(1.0);
      await session.setGainFactors(
        trackLevel: selectedTrackLevel,
        preamp: _eqPreampUserScale,
        sleepFade: _sleepFadeScale,
        focusDuck: _isDucked ? (_audioFocusLevel == 1 ? 0.18 : MusicProvider._duckLevel) : 1.0,
      );
      var requestedStartPosition = Duration.zero;
      if (resume && _resumeSongId == selected.id && _resumePositionMs > 0) {
        final durationMs = selected.duration.inMilliseconds;
        final safeMs = _resumePositionMs
            .clamp(0, durationMs > 0 ? durationMs : _resumePositionMs)
            .toInt();
        requestedStartPosition = Duration(milliseconds: safeMs);
      }
      await session.seek(requestedStartPosition);
      if (!_playbackIntentGate.isCurrent(intentToken)) return false;
      await session.play();

      final previousId = currentSong?.id;
      final nativeSelectionCommitted =
          session.currentSong?.id == selected.id &&
          session.currentSong?.filePath.trim() == selected.filePath.trim() &&
          session.queueIndex == nextIndex;
      if (nativeSelectionCommitted) {
        // Synchronous session getters can expose the incoming item before the
        // state stream has drained older outgoing-item snapshots. Reconcile the
        // readable native state, but retain the selection fence until a matching
        // state-stream event confirms this exact occurrence.
        _reconcileMedia3ProviderSession();
      } else {
        // loadQueue/play may complete before Media3 publishes its new timeline.
        // Do not let the previous item's still-readable snapshot roll the
        // just-accepted library selection back to the old player UI.
        currentSong = selected;
        _queueIndex = nextIndex;
        currentDuration = selected.duration;
        currentPosition = requestedStartPosition;
      }
      isPlaying = session.isPlaying;
      _lastCompletionSongId = null;
      _crossfadeInProgress = false;
      _automaticCrossfadeInFlight = false;
      _gaplessWindow.active = false;
      _gaplessWindow.songIds = const [];
      _podcastSession.onSongStarted(
        modes: _modes,
        song: selected,
        resumePosition: resume ? session.position : null,
      );
      _audiobookSession.onSongStarted(
        modes: _modes,
        song: selected,
        resumePosition: resume ? session.position : null,
      );
      _modes?.onPlaybackStarted(selected, position: session.position);
      if (previousId != selected.id) {
        unawaited(_finishHistoryEvent());
        unawaited(_startHistoryEvent(selected));
      }
      await _persistQueue();

      notifyListeners();
      await ResonateDiagnostics.record('media3_provider_play_committed', {
        'songId': selected.id,
        'queueIndex': nextIndex,
        'playing': session.isPlaying,
        'positionMs': session.position.inMilliseconds,
      });
      return true;
    } catch (error, stack) {
      _media3PendingSelectionSongId = null;
      _media3PendingSelectionPath = null;
      _media3PendingSelectionQueueIndex = null;
      _userWantsPlaying = false;
      isPlaying = false;
      debugPrint('Media3 provider play failed: $error');
      debugPrint('$stack');
      await ResonateDiagnostics.record('media3_provider_command_failed', {
        'command': 'play',
        'songId': song.id,
        'error': error.toString(),
      });

      notifyListeners();
      return false;
    } finally {
      _loadingSource = false;
    }
  }

  void _reconcileMedia3ProviderSession() {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) return;
    final nativeSong = session.currentSong;
    final nativeIndex = Media3MusicProviderAdapter.resolveCurrentQueueIndex(
      _queue,
      mediaId: nativeSong?.id,
      playableIndex: session.queueIndex ?? -1,
    );
    if (nativeIndex != null) {
      _queueIndex = nativeIndex;
      currentSong = _queue[nativeIndex];
    } else if (nativeSong != null) {
      final matches = _queue.where((song) => song.id == nativeSong.id);
      if (matches.length == 1) {
        currentSong = matches.first;
        _queueIndex = _queue.indexOf(matches.first);
      }
    }
    currentPosition = session.position;
    currentDuration = session.duration ?? currentSong?.duration;
    isPlaying = session.isPlaying;
  }

  void _acceptMedia3ProviderState(Media3ProviderState state) {
    if (!_media3ProviderSessionActive || _disposed) return;
    final session = _media3ProviderSession;
    if (session == null) return;
    final eventSongId = state.mediaId ?? state.currentSong?.id;
    if (RepeatModeTransitionPolicy.shouldIgnoreRetiredDeckCompletion(
      isCompleted: state.isCompleted,
      retiredDeckId: _lastRetiredCrossfadeDeckId,
      retiredSongId: _lastRetiredCrossfadeSongId,
      eventDeckId: state.activeDeckId,
      eventSongId: eventSongId,
    )) {
      unawaited(ResonateDiagnostics.record(
        'media3_retired_deck_completion_ignored',
        {
          'songId': eventSongId,
          'eventDeckId': state.activeDeckId,
          'retiredDeckId': _lastRetiredCrossfadeDeckId,
          'queueIndex': state.queueIndex,
          'crossfadeStatus': state.crossfadeStatus,
          'reason': 'late_completion_after_deck_promotion',
        },
      ));
      return;
    }
    // Publish only snapshots that passed the retired-deck completion fence.
    _media3ShadowState = state;
    final pendingSongId = _media3PendingSelectionSongId;
    var pendingSelectionMismatch = false;
    if (pendingSongId != null) {
      final pendingPath = _media3PendingSelectionPath;
      final pendingIndex = _media3PendingSelectionQueueIndex;
      final statePath = state.currentSong?.filePath.trim();
      final matchesPending = state.mediaId == pendingSongId &&
          (pendingPath == null || statePath == null || statePath == pendingPath) &&
          (pendingIndex == null || state.queueIndex == null ||
              state.queueIndex == pendingIndex);
      if (matchesPending) {
        _media3PendingSelectionSongId = null;
        _media3PendingSelectionPath = null;
        _media3PendingSelectionQueueIndex = null;
      } else {
        // Fence track identity, duration, position and completion from the
        // outgoing timeline, but do not discard the native transport state.
        // isPlaying belongs to the MediaSession itself, not to a queue row;
        // dropping these snapshots made the Play/Pause control stale until a
        // later timeline refresh happened to match the selected occurrence.
        pendingSelectionMismatch = true;
      }
    }
    final oldSongId = currentSong?.id;
    final previousQueueIndex = _queueIndex;
    final previousPosition = currentPosition;
    // While a library selection is awaiting its matching native timeline
    // event, an outgoing snapshot must not mutate the optimistic selection.
    // Keep this guard around identity reconciliation itself (not merely around
    // the later position update); otherwise the stale row is assigned before
    // the pending-selection early return can protect the UI.
    if (!pendingSelectionMismatch) {
      final resolvedIndex = Media3MusicProviderAdapter.resolveCurrentQueueIndex(
        _queue,
        mediaId: state.mediaId,
        playableIndex: state.queueIndex ?? -1,
      );
      if (resolvedIndex != null) {
        _queueIndex = resolvedIndex;
        currentSong = _queue[resolvedIndex];
      } else if (state.currentSong != null) {
        // State with an unresolved queue occurrence is not allowed to rewrite
        // the provider queue index. A unique ID match is safe; duplicates are not.
        final matches = _queue.where((song) =>
            song.id == state.currentSong!.id && state.currentSong!.filePath.trim().isNotEmpty);
        if (matches.length == 1) {
          currentSong = matches.first;
          _queueIndex = _queue.indexOf(matches.first);
        }
      }
    }
    final songChanged = currentSong != null && oldSongId != currentSong!.id;
    final activeDeckId = state.activeDeckId == 'B' ? 'B' : 'A';
    final activeSongId = currentSong?.id;
    if (activeSongId != null &&
        (_dspHintedActiveSongId != activeSongId ||
            _dspHintedActiveDeckId != activeDeckId)) {
      _dspHintedActiveSongId = activeSongId;
      _dspHintedActiveDeckId = activeDeckId;
      unawaited(_applyMedia3DspAnalysisHint(
        song: currentSong!,
        deckId: activeDeckId,
        standby: false,
      ));
    }
    if (songChanged) {
      currentDuration = state.duration ?? currentSong!.duration;
      _lastCompletionSongId = null;
    }
    // Notification, headset and Android Auto controls can change the native
    // MediaSession repeat mode without going through MusicProvider.setRepeatMode.
    // Ignore the temporary native repeat-off window used by Repeat One DJ handoffs.
    final observedRepeatMode = switch (state.repeatMode) {
      'one' => PlaybackRepeatMode.one,
      'all' => PlaybackRepeatMode.all,
      _ => PlaybackRepeatMode.off,
    };
    if (!_repeatSelfFadeExecuting &&
        !_repeatSelfHandoffInFlight &&
        !_repeatSelfHandoffArmed &&
        _repeatModeCommandPendingGeneration == 0 &&
        observedRepeatMode != _repeatMode) {
      final transitionActive = _crossfadeInProgress ||
          _automaticCrossfadeInFlight || _crossfadePreloadInFlight ||
          _preloadedNextSongId != null;
      if (transitionActive) {
        _cancelAutomaticPlaybackWork(reason: 'external_repeat_mode_changed');
      }
      final previousMode = _repeatMode;
      _repeatSelfDjPlanning = false;
      _repeatSelfDjPreloadInFlight = false;
      _repeatSelfDjPreparation = null;
      _repeatMode = observedRepeatMode;
      unawaited(ResonateDiagnostics.record('media3_repeat_mode_external_change', {
        'previousMode': previousMode.name,
        'observedMode': observedRepeatMode.name,
        'songId': currentSong?.id,
        'queueIndex': _queueIndex,
        'positionMs': state.position.inMilliseconds,
        'activeDeckId': state.activeDeckId,
        'crossfadeStatus': state.crossfadeStatus,
        'transitionWasActive': transitionActive,
      }));
    } else if (!_repeatSelfFadeExecuting &&
        !_repeatSelfHandoffInFlight &&
        !_repeatSelfHandoffArmed &&
        _repeatModeCommandPendingGeneration != 0 &&
        observedRepeatMode != _repeatMode) {
      unawaited(ResonateDiagnostics.record('media3_repeat_mode_stale_snapshot_ignored', {
        'requestedMode': _repeatMode.name,
        'observedMode': observedRepeatMode.name,
        'pendingGeneration': _repeatModeCommandPendingGeneration,
        'songId': currentSong?.id,
        'queueIndex': _queueIndex,
        'positionMs': state.position.inMilliseconds,
        'activeDeckId': state.activeDeckId,
        'crossfadeStatus': state.crossfadeStatus,
      }));
    }
    if (pendingSelectionMismatch) {
      // Preserve the optimistic library selection and its zero/resume position
      // until Media3 confirms the selected occurrence, while still reflecting
      // the authoritative session-level play/pause state immediately.
      isPlaying = state.isPlaying;

      notifyListeners();
      return;
    }
    currentPosition = state.position;
    if (songChanged) {
      // The incoming snapshot already belongs to the next song. Finalize the
      // outgoing history row with the last position observed for that song,
      // not the new track's position (or a stale legacy-player position).
      unawaited(_finishHistoryEvent(
        finalPositionMs: previousPosition.inMilliseconds,
        expectedSongId: oldSongId,
      ));
      unawaited(_startHistoryEvent(currentSong!));
    }
    // Media3 is the canonical position source after cutover. Keep the active
    // listening event checkpoint current so a crossfade handoff does not
    // misclassify a nearly/full-length listen as a skip.
    if (currentSong != null &&
        _historySession.activeEvent?.songId == currentSong!.id) {
      _historySession.positionMs = state.position.inMilliseconds;
    }
    if (state.isPlaying &&
        !_crossfadeInProgress &&
        !CrossfadeRuntime.nativeTransitionOwnsDecks(state.crossfadeStatus)) {
      _maybeStartAutomaticCrossfade(state.position);
    }
    if (!state.isCompleted &&
        state.position + const Duration(seconds: 1) < previousPosition) {
      _lastCompletionSongId = null;
    }
    currentDuration = state.duration ?? currentSong?.duration;
    // Keep the persisted queue occurrence aligned with native promotion. A
    // resume checkpoint for the incoming track is useless if the saved queue
    // index still points at the outgoing track after process death.
    if (oldSongId != currentSong?.id || previousQueueIndex != _queueIndex) {
      unawaited(_persistQueue());
    }
    // Persist from canonical Media3 observations so force-stop recovery does
    // not depend on a Flutter lifecycle callback being delivered.
    _persistResumePosition();
    // Buffering does not clear the user's play intent. isPlaying is strictly
    // the reconciled native state, not an optimistic command flag.
    isPlaying = state.isPlaying;
    if (state.isCompleted) {
      final completedId = currentSong?.id;
      if (completedId != null && completedId != _lastCompletionSongId) {
        _lastCompletionSongId = completedId;
        unawaited(_handleMedia3ProviderCompletion(completedId));
      }
    } else if (state.hasError) {
      final errorFingerprint = '${currentSong?.id ?? 'unknown'}|${state.error ?? 'unknown'}';
      if (_lastMedia3ProviderErrorFingerprint != errorFingerprint) {
        _lastMedia3ProviderErrorFingerprint = errorFingerprint;
        unawaited(ResonateDiagnostics.record('media3_provider_state_error', {
          'songId': currentSong?.id,
          'error': state.error,
        }));
      }
    } else {
      _lastMedia3ProviderErrorFingerprint = null;
    }

    notifyListeners();
    _armEndOfTrackWatchdog();
    if (!state.isPlaying &&
        state.playWhenReady &&
        !state.isBuffering &&
        !state.isCompleted) {
      _recoverMedia3ProviderPlayback();
    }
  }

  /// Resolve measured PCM metrics off the playback thread, then apply them
  /// only to the physical deck that still owns this exact song occurrence.
  /// Background hint writes never preempt an active DJ/crossfade/user controller.
  Future<void> _applyMedia3DspAnalysisHint({
    required Song song,
    required String deckId,
    required bool standby,
  }) async {
    if (!_media3ProviderSessionActive ||
        _disposed ||
        !const {'A', 'B'}.contains(deckId) ||
        song.id.trim().isEmpty) return;
    final generation = (_dspAnalysisHintGenerations[deckId] ?? 0) + 1;
    _dspAnalysisHintGenerations[deckId] = generation;
    bool currentRequest() =>
        !_disposed &&
        _media3ProviderSessionActive &&
        _dspAnalysisHintGenerations[deckId] == generation &&
        (standby
            ? _preloadedNextSongId == song.id &&
                _preloadedNextQueueIndex == _crossfadeTargetIndex &&
                _preloadedNextPath == song.filePath.trim() &&
                (_media3ShadowState?.activeDeckId ?? 'A') != deckId
            : currentSong?.id == song.id &&
                (_media3ShadowState?.activeDeckId ?? 'A') == deckId);
    try {
      final analysisService = _djAnalysis ??= DjAnalysisService();
      // Playback consumes an existing, fully measured profile only.
      // It must never launch offline decoding/analysis during app startup,
      // song selection, or preload. DJ analysis can populate this cache
      // independently; a missing profile simply means no deck hint yet.
      final profile = await analysisService.getProfile(song.id);
      if (!currentRequest()) {
        await ResonateDiagnostics.record('media3_dsp_analysis_hint_skipped', {
          'deckId': deckId,
          'songId': song.id,
          'standby': standby,
          'reason': 'request_stale_after_profile_lookup',
          'stage': 'profile_lookup',
          'generation': generation,
        });
        return;
      }
      if (profile == null) {
        await ResonateDiagnostics.record('media3_dsp_analysis_hint_skipped', {
          'deckId': deckId,
          'songId': song.id,
          'standby': standby,
          'reason': 'profile_unavailable',
          'stage': 'profile_lookup',
          'generation': generation,
        });
        return;
      }
      final profileRejection = profile.songId != song.id
          ? 'profile_song_mismatch'
          : !profile.dspAnalysis.isMeasured
              ? 'profile_not_measured'
              : !profile.dspAnalysis.isValid
                  ? 'profile_invalid'
                  : profile.dspAnalysis.maxSafeBassDb == null
                      ? 'max_safe_bass_unavailable'
                      : null;
      if (profileRejection != null) {
        await ResonateDiagnostics.record('media3_dsp_analysis_hint_skipped', {
          'deckId': deckId,
          'songId': song.id,
          'standby': standby,
          'reason': profileRejection,
          'stage': 'profile_validation',
          'profileSongIdMatches': profile.songId == song.id,
          'isMeasured': profile.dspAnalysis.isMeasured,
          'isValid': profile.dspAnalysis.isValid,
          'hasMaxSafeBassDb': profile.dspAnalysis.maxSafeBassDb != null,
          'analysisVersion': profile.analysisVersion,
        });
        return;
      }

      final lease = await playbackControlArbiter.acquire(
        owner: 'dsp_analysis_hint',
        priority: PlaybackControlPriority.background,
      );
      if (lease == null) {
        await ResonateDiagnostics.record('media3_dsp_analysis_hint_skipped', {
          'deckId': deckId,
          'songId': song.id,
          'standby': standby,
          'reason': 'arbiter_lease_unavailable',
          'activeOwner': playbackControlArbiter.activeOwner,
        });
        return;
      }
      try {
        final requestCurrentBeforeWrite = currentRequest();
        final writeAuthorized = requestCurrentBeforeWrite &&
            lease.authorizeWrite('dsp:analysis_hint:$deckId:$song.id');
        if (!writeAuthorized) {
          await ResonateDiagnostics.record('media3_dsp_analysis_hint_skipped', {
            'deckId': deckId,
            'songId': song.id,
            'standby': standby,
            'reason': requestCurrentBeforeWrite
                ? 'arbiter_write_not_authorized'
                : 'request_stale_before_native_write',
            'leaseCurrent': lease.isCurrent,
            'activeOwner': playbackControlArbiter.activeOwner,
          });
          return;
        }
        final metrics = profile.dspAnalysis;
        final bridgeResult = await AudioEffectsBridge.setLiveDspDeckAnalysisHintDetailed(
          deckId: deckId,
          songId: song.id,
          samplePeakDb: metrics.samplePeakDb,
          truePeakDb: metrics.truePeakDb,
          rmsDb: metrics.rmsDb,
          crestDb: metrics.crestDb,
          bassEnergyDb: metrics.bassEnergyDb,
          maxSafeBassDb: metrics.maxSafeBassDb,
        );
        final bridgeAccepted = bridgeResult['ok'] == true;
        final leaseCurrentAfterBridge = lease.isCurrent;
        final requestCurrentAfterBridge = currentRequest();
        final accepted = bridgeAccepted &&
            leaseCurrentAfterBridge &&
            requestCurrentAfterBridge;
        await ResonateDiagnostics.record('media3_dsp_analysis_hint', {
          'deckId': deckId,
          'songId': song.id,
          'applied': accepted,
          'bridgeAccepted': bridgeAccepted,
          'bridgeReason': bridgeResult['reason'],
          'bridgeError': bridgeResult['error'],
          'leaseCurrentAfterBridge': leaseCurrentAfterBridge,
          'requestCurrentAfterBridge': requestCurrentAfterBridge,
          'standby': standby,
          'analysisVersion': profile.analysisVersion,
        });
      } finally {
        await lease.release();
      }
    } catch (error) {
      await ResonateDiagnostics.record('media3_dsp_analysis_hint_failed', {
        'deckId': deckId,
        'songId': song.id,
        'standby': standby,
        'error': error.toString(),
      });
    }
  }

  Future<void> _handleMedia3ProviderCompletion(String completedSongId) async {
    if (!_media3ProviderSessionActive || _disposed) return;
    final completionTransportEpoch = _userTransportEpoch;
    final completionSession = _media3ProviderSession;
    await ResonateDiagnostics.record('completion_detected', {
      'engine': 'media3',
      'songId': completedSongId,
      'currentSongId': currentSong?.id,
      'queueIndex': _queueIndex,
      'queueLength': _queue.length,
      'upcomingSongIds': _queue.skip(_queueIndex + 1).take(5).map((song) => song.id).toList(),
      'repeatMode': _repeatMode.name,
      'userWantsPlaying': _userWantsPlaying,
      'crossfadeInProgress': _crossfadeInProgress,
      'automaticCrossfadeInFlight': _automaticCrossfadeInFlight,
      'preloadInFlight': _crossfadePreloadInFlight,
      'crossfadeStatus': completionSession?.crossfadeStatus,
      'activeDeckId': _media3ShadowState?.activeDeckId,
      'nativeMediaId': completionSession?.currentSong?.id,
      'nativeQueueIndex': completionSession?.queueIndex,
      'nativePositionMs': completionSession?.position.inMilliseconds,
      'nativeIsPlaying': completionSession?.isPlaying,
      'transportEpoch': completionTransportEpoch,
    });
    // A native completion from the outgoing deck is expected during a
    // crossfade. The transition owns advancement until it either commits or
    // performs its same-session fallback.
    if (_crossfadeInProgress ||
        _automaticCrossfadeInFlight ||
        _repeatSelfHandoffInFlight ||
        _crossfadePreloadInFlight) {
      // Defer instead of dropping: if a transition is cancelled without
      // promoting a new deck, the still-active completed track must advance.
      _pendingMedia3CompletionSongId = completedSongId;
      _pendingMedia3CompletionDeckId =
          _media3ShadowState?.activeDeckId ?? 'A';
      _pendingMedia3CompletionTransportEpoch = completionTransportEpoch;
      await ResonateDiagnostics.record('media3_provider_completion_deferred', {
        'songId': completedSongId,
        'activeDeckId': _pendingMedia3CompletionDeckId,
        'transportEpoch': completionTransportEpoch,
      });
      return;
    }
    // Completion observation can be delivered asynchronously after the user
    // has already paused at the end of a track. Explicit pause intent wins;
    // never turn a late completion callback into an automatic next/play.
    if (!_userWantsPlaying) {
      await ResonateDiagnostics.record('media3_provider_completion_ignored', {
        'songId': completedSongId,
        'reason': 'user_paused',
      });
      return;
    }
    _endOfTrackWatchdog?.cancel();
    _endOfTrackWatchdog = null;
    final completedSong = currentSong;
    if (completedSong != null && completedSong.id == completedSongId) {
      _modes?.onPlaybackCompleted(completedSong);
    }
    currentPosition = currentDuration ?? currentPosition;

    notifyListeners();
    await ResonateDiagnostics.record('media3_provider_completion_observed', {
      'songId': completedSongId,
      'queueIndex': _queueIndex,
      'queueLength': _queue.length,
      'repeatMode': _repeatMode.name,
    });
    // A Pause/Next/Previous may arrive while the diagnostic/history boundary
    // yields. Never let this old completion mint a fresh transport token.
    if (_disposed ||
        completionTransportEpoch != _userTransportEpoch ||
        !_userWantsPlaying ||
        _crossfadeInProgress ||
        _automaticCrossfadeInFlight ||
        _repeatSelfHandoffInFlight ||
        currentSong?.id != completedSongId) {
      await ResonateDiagnostics.record('media3_provider_completion_ignored', {
        'songId': completedSongId,
        'reason': 'transport_changed_before_advance',
        'completionEpoch': completionTransportEpoch,
        'currentEpoch': _userTransportEpoch,
      });
      return;
    }
    if (!_completionAdvanceInProgress) {
      await onTrackEnded(completedSongId);
    }
  }

  void _drainPendingMedia3Completion() {
    // A preload may finish while the full crossfade is still running. Keep
    // the pending completion until the final owner has released the transition.
    if (_crossfadeInProgress ||
        _automaticCrossfadeInFlight ||
        _repeatSelfHandoffInFlight ||
        _crossfadePreloadInFlight) {
      return;
    }
    final songId = _pendingMedia3CompletionSongId;
    final deckId = _pendingMedia3CompletionDeckId;
    final transportEpoch = _pendingMedia3CompletionTransportEpoch;
    _pendingMedia3CompletionSongId = null;
    _pendingMedia3CompletionDeckId = null;
    _pendingMedia3CompletionTransportEpoch = null;
    if (songId == null ||
        deckId == null ||
        transportEpoch == null ||
        _disposed ||
        !_userWantsPlaying ||
        transportEpoch != _userTransportEpoch ||
        currentSong?.id != songId ||
        (_media3ShadowState?.activeDeckId ?? 'A') != deckId) {
      return;
    }
    unawaited(_handleMedia3ProviderCompletion(songId));
  }

  /// Recover a completed Media3 item when a transition owner has stopped
  /// making progress. A native completion is emitted once, so waiting for a
  /// second state event here can strand the queue indefinitely.
  Future<void> _recoverMedia3CompletionAfterStalledTransition({
    required String expectedSongId,
    required int expectedQueueIndex,
    required Duration expectedDuration,
  }) async {
    final session = _media3ProviderSession;
    final recoveryEpoch = _userTransportEpoch;
    if (session == null ||
        !_media3ProviderSessionActive ||
        _disposed ||
        !_userWantsPlaying ||
        currentSong?.id != expectedSongId ||
        _queueIndex != expectedQueueIndex) {
      return;
    }

    // The native deck identity wins over a stale Flutter shadow snapshot. If
    // Media3 has already promoted the incoming occurrence, reconcile it rather
    // than treating the outgoing completion as permission to advance again.
    final nativeSong = session.currentSong;
    final nativeIndex = session.queueIndex;
    if (nativeSong != null &&
        (nativeSong.id != expectedSongId || nativeIndex != expectedQueueIndex)) {
      _reconcileMedia3ProviderSession();
      return;
    }

    final transitionWasStalled = _crossfadeInProgress ||
        _automaticCrossfadeInFlight ||
        _crossfadePreloadInFlight;
    if (transitionWasStalled) {
      final invalidatedGeneration = _automaticTransitionGeneration;
      await ResonateDiagnostics.record(
        'media3_completion_transition_recovery_started',
        {
          'songId': expectedSongId,
          'queueIndex': expectedQueueIndex,
          'transitionGeneration': invalidatedGeneration,
          'crossfadeStatus': session.crossfadeStatus,
          'preloadInFlight': _crossfadePreloadInFlight,
        },
      );
      if (_disposed ||
          recoveryEpoch != _userTransportEpoch ||
          !_userWantsPlaying ||
          currentSong?.id != expectedSongId ||
          _queueIndex != expectedQueueIndex) {
        return;
      }

      // Revoke the transition's lease before cleanup. Its late Future
      // continuations will fail their generation check and cannot promote,
      // restore stale gain, or mutate the next queue item.
      _automaticTransitionGeneration++;
      _media3PreloadGeneration++;
      _crossfadeInProgress = false;
      _automaticCrossfadeInFlight = false;
      _crossfadePreloadInFlight = false;
      _transitionArmedAt = null;
      _preloadedNextSongId = null;
      _media3DjTransitionPreparation = null;
      _crossfadeRuntime.clearDeferredTransition();
      // The recovery path is now the sole owner of this completion. Remove
      // only the matching deferred observation so a late transition finally
      // cannot replay it after the queue has advanced.
      if (_pendingMedia3CompletionSongId == expectedSongId &&
          _pendingMedia3CompletionTransportEpoch == recoveryEpoch) {
        _pendingMedia3CompletionSongId = null;
        _pendingMedia3CompletionDeckId = null;
        _pendingMedia3CompletionTransportEpoch = null;
      }

      try {
        await session.cancelCrossfade().timeout(
          const Duration(milliseconds: 1200),
        );
      } catch (error) {
        await ResonateDiagnostics.record(
          'media3_completion_transition_cancel_failed',
          {
            'songId': expectedSongId,
            'error': error.toString(),
          },
        );
      }
      if (_disposed ||
          recoveryEpoch != _userTransportEpoch ||
          !_userWantsPlaying ||
          currentSong?.id != expectedSongId ||
          _queueIndex != expectedQueueIndex) {
        return;
      }
      final cleanupErrors = <String>[];
      try {
        await session.clearDeckEqOverlay(deck: 'standby');
      } catch (error) {
        cleanupErrors.add('clear_standby_overlay: $error');
        await ResonateDiagnostics.record(
          'media3_completion_transition_cleanup_failed',
          {'songId': expectedSongId, 'stage': 'clear_standby_overlay', 'error': error.toString()},
        );
      }
      try {
        final speed = session.playbackSpeed.clamp(0.5, 2.0).toDouble();
        await session.setDeckPlaybackSpeeds(
          activeSpeed: speed,
          standbySpeed: speed,
        );
      } catch (error) {
        cleanupErrors.add('reset_deck_speeds: $error');
        await ResonateDiagnostics.record(
          'media3_completion_transition_cleanup_failed',
          {'songId': expectedSongId, 'stage': 'reset_deck_speeds', 'error': error.toString()},
        );
      }
      try {
        await _restoreDjTransitionSfx();
      } catch (error) {
        cleanupErrors.add('restore_transition_sfx: $error');
        await ResonateDiagnostics.record(
          'media3_completion_transition_cleanup_failed',
          {'songId': expectedSongId, 'stage': 'restore_transition_sfx', 'error': error.toString()},
        );
      }
      _reconcileMedia3ProviderSession();
      await ResonateDiagnostics.record('transition_recovered', {
        'engine': 'media3',
        'recovery': 'stalled_transition_completion',
        'songId': expectedSongId,
        'queueIndex': expectedQueueIndex,
        'queueLength': _queue.length,
        'upcomingSongIds': _queue.skip(expectedQueueIndex + 1).take(5).map((song) => song.id).toList(),
        'transitionGeneration': _automaticTransitionGeneration,
        'transportEpoch': recoveryEpoch,
        'crossfadeStatus': session.crossfadeStatus,
        'playing': session.isPlaying,
        'completed': session.isCompleted,
        'cleanupErrors': cleanupErrors,
      });
      await ResonateDiagnostics.record(
        'media3_completion_transition_recovered',
        {
          'songId': expectedSongId,
          'queueIndex': expectedQueueIndex,
          'transitionGeneration': _automaticTransitionGeneration,
          'crossfadeStatus': session.crossfadeStatus,
          'playing': session.isPlaying,
          'completed': session.isCompleted,
        },
      );
    }

    if (_disposed ||
        recoveryEpoch != _userTransportEpoch ||
        !_userWantsPlaying ||
        currentSong?.id != expectedSongId ||
        _queueIndex != expectedQueueIndex ||
        !(session.isCompleted ||
            (!session.isPlaying &&
                session.position >=
                    expectedDuration - const Duration(milliseconds: 400)))) {
      return;
    }

    // Re-enter the canonical completion path; it applies repeat-one/repeat-all
    // and failed-track handling and owns the exactly-once queue advance.
    await _handleMedia3ProviderCompletion(expectedSongId);
  }

  void _recoverMedia3ProviderPlayback() {
    final session = _media3ProviderSession;
    if (session == null ||
        !_media3ProviderSessionActive ||
        !_userWantsPlaying ||
        !(_media3ShadowState?.playWhenReady ?? false) ||
        _focusLostAt != null ||
        _loadingSource ||
        _transportInFlight ||
        _completionAdvanceInProgress ||
        _recentlyUserPaused ||
        session.isCompleted ||
        session.isBuffering ||
        !session.isReady ||
        session.isPlaying) {
      return;
    }
    final now = DateTime.now();
    if (_lastSilentRecoverAt != null &&
        now.difference(_lastSilentRecoverAt!) < const Duration(seconds: 4)) {
      return;
    }
    _lastSilentRecoverAt = now;
    // Recovery is speculative work. A pause/next/previous command can arrive
    // while communication state or audio focus is being queried, so bind this
    // recovery to the transport epoch and revalidate immediately before play.
    final recoveryTransportEpoch = _userTransportEpoch;
    bool stillOwnsRecovery() =>
        recoveryTransportEpoch == _userTransportEpoch &&
        _media3ProviderSessionActive &&
        identical(_media3ProviderSession, session) &&
        !_disposed &&
        _userWantsPlaying &&
        !_recentlyUserPaused &&
        (_media3ShadowState?.playWhenReady ?? false);
    bool sessionStillNeedsRecovery() =>
        stillOwnsRecovery() &&
        session.isReady &&
        !session.isBuffering &&
        !session.isCompleted &&
        !session.isPlaying;
    unawaited(() async {
      try {
        if (!sessionStillNeedsRecovery()) return;
        if (await _isCommunicationActive()) return;
        if (!sessionStillNeedsRecovery()) return;
        await session.setAudioFocusHandling(true);
        // Focus acquisition is asynchronous: native playback may recover on
        // its own while it is pending. Re-check both user authority and native
        // state so the watchdog never restarts an already-running deck.
        if (!sessionStillNeedsRecovery()) return;
        await session.play();
        await ResonateDiagnostics.record('media3_provider_recovery', {
          'songId': session.currentSong?.id ?? currentSong?.id,
          'playing': session.isPlaying,
          'positionMs': session.position.inMilliseconds,
          'transportEpoch': recoveryTransportEpoch,
        });
      } catch (error) {
        await ResonateDiagnostics.record('media3_provider_recovery_failed', {
          'songId': currentSong?.id,
          'error': error.toString(),
        });
      }
    }());
  }
}
