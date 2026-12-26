import '../models/song.dart';
import 'playback_snapshot.dart';

/// The transport/state contract a playback engine must provide to Resonate.
///
/// This contract is engine-neutral. DSP, audio-session routing, leveling,
/// focus ducking, and crossfade must be integrated into the chosen backend's
/// runtime before MusicProvider switches production playback authority.
abstract interface class PlaybackBackend {
  Stream<PlaybackSnapshot> get states;

  Future<void> loadQueue(List<Song> songs, {int startIndex = 0});
  Future<void> clearQueue();
  Future<PlaybackSnapshot> currentState();

  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> next();
  Future<void> previous();
  Future<void> setVolume(double value);
  Future<void> setGainFactors({
    double? trackLevel,
    double? preamp,
    double? sleepFade,
    double? focusDuck,
  });
  Future<void> setRepeatMode(PlaybackQueueRepeatMode mode);
  Future<void> setShuffleMode(bool enabled);
}

/// Optional capability for explicit ownership of Android audio-focus requests.
/// Disabling requests is safe only after another playback owner has taken over.
abstract interface class PlaybackAudioFocusBackend {
  Future<void> setAudioFocusHandling(bool enabled);
}

/// Optional playback-rate capability. Backends without native speed support
/// remain valid, but the provider-facing session must report it as unsupported.
abstract interface class PlaybackSpeedBackend {
  Future<void> setPlaybackSpeed(double speed);
}

/// Optional capability for DJ transitions that require independent rates on
/// the outgoing and prepared incoming Media3 decks.
abstract interface class PlaybackDeckSpeedBackend {
  Future<void> setDeckPlaybackSpeeds({
    required double activeSpeed,
    required double standbySpeed,
  });
}

/// Optional atomic speed/pitch capability for independent logical DJ decks.
abstract interface class PlaybackDeckParametersBackend {
  Future<void> setDeckPlaybackParameters({
    required double activeSpeed,
    required double activePitch,
    required double standbySpeed,
    required double standbyPitch,
  });
}

/// Optional gain trim for an automatic DJ pair. Values are linear multipliers
/// applied independently to active and standby decks, never to master volume.
abstract interface class PlaybackAutomaticDjGainBackend {
  Future<void> setAutomaticDjPairGains({
    required double activeGain,
    required double standbyGain,
  });
  Future<void> clearAutomaticDjPairGains();
}

/// Optional capability for DJ transition filters that target one deck only.
abstract interface class PlaybackDeckEqOverlayBackend {
  Future<void> setDeckEqOverlay({
    required String deck,
    required List<double> centersHz,
    required List<double> gainsDb,
  });
  Future<void> clearDeckEqOverlay({required String deck});
}

/// Optional capability for short auxiliary effects owned by the playback backend.
/// Auxiliary audio is mixed by the Media3 service and never replaces the
/// canonical queue item or creates a second MediaSession/transport authority.
/// Isolated audition capability; never takes ownership of canonical playback.
abstract interface class PlaybackTransitionPreviewTelemetryBackend {
  Stream<Map<String, Object?>> get transitionPreviewStates;
}

abstract interface class PlaybackTransitionPreviewBackend {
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
  });
  Future<void> stopTransitionPreview();
  Future<void> pauseTransitionPreview();
  Future<void> resumeTransitionPreview();
  Future<void> seekTransitionPreview(Duration position);
}

abstract interface class PlaybackVoiceCueBackend {
  Future<void> playVoiceCueSound(Uri uri, {double volume = 1.0});
  Future<void> stopVoiceCueSound();
}

abstract interface class PlaybackAuxiliaryEffectsBackend {
  Future<void> playAuxiliarySound(
    Uri uri, {
    required double volume,
    Duration startPosition = Duration.zero,
    Duration? endPosition,
  });
  Future<void> setAuxiliarySoundVolume(double volume);
  Future<void> stopAuxiliarySound();
}

/// Optional capability for reconciling queue edits without resetting the active player.
/// Backends that do not implement this retain their existing full-load fallback.
abstract interface class PlaybackPlaylistSyncBackend {
  Future<void> synchronizeQueue(List<Song> songs);
}

/// Optional capability for safely cueing a prepared incoming deck.
abstract interface class PlaybackStandbyCueBackend {
  Future<void> seekStandby({
    required Duration position,
    required String expectedMediaId,
    required int expectedQueueIndex,
  });
}

/// Optional crossfade capability for engines that own two synchronized decks.
/// A backend without this capability must not emulate a crossfade by starting a
/// second independent playback authority.
abstract interface class PlaybackCrossfadeCurveBackend {
  Future<void> setCrossfadeCurve(String curve);
}

abstract interface class PlaybackCrossfadeBackend {
  Future<void> preloadNext(
    Song song, {
    List<Song>? queue,
    int? startIndex,
    Duration startPosition = Duration.zero,
  });
  Future<void> crossfade({required Duration duration});
  Future<void> cancelCrossfade();
}

/// Optional capability for the dedicated persistent A/B DJ deck lifecycle.
abstract interface class PlaybackDjDeckBackend {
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
abstract interface class PlaybackDjScratchReadinessBackend {
  Future<bool> isDjScratchControlReady({
    required String deckId,
    required String expectedMediaId,
  });
}

/// Optional automatic-only loop command. Kept separate from manual DJ A/B controls.
abstract interface class PlaybackAutomaticDjLoopBackend {
  Future<void> setAutomaticDjLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required Duration triggerAt,
    required int repeatCount,
    required String expectedMediaId,
  });
}

/// Optional low-latency control channel for native DJ scratch.
abstract interface class PlaybackDjScratchBackend {
  Future<void> setDjScratchControl({
    required String deckId,
    required String expectedMediaId,
    required bool active,
    required double velocity,
    required Duration anchor,
  });
}

/// Optional native lifecycle for a future continuous-PCM scratch release.
abstract interface class PlaybackDjScratchReleaseBackend {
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

/// Repeat behavior shared by backend implementations.
enum PlaybackQueueRepeatMode {
  off('off'),
  one('one'),
  all('all');

  const PlaybackQueueRepeatMode(this.nativeValue);

  final String nativeValue;
}


/// Optional playback-pitch capability. Kept separate from the core session
/// contract so backends without pitch control remain source-compatible.
abstract interface class PlaybackPitchBackend {
  Future<void> setPlaybackPitch(double pitch);
}
