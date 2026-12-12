part of 'music_provider.dart';

/// Crossfade orchestration is Media3-only. The native session owns standby
/// preparation, transition timing, deck promotion, and recovery.
extension CrossfadeOrchestration on MusicProvider {
  Future<void> _preloadNextForCrossfade() async {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) return;
    await _preloadNextForMedia3Crossfade();
  }

  Future<void> _runAutomaticCrossfade() async {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) {
      _automaticCrossfadeInFlight = false;
      _crossfadeInProgress = false;
      _transitionArmedAt = null;
      return;
    }
    try {
      await _runMedia3AutomaticCrossfade();
    } catch (error) {
      _automaticCrossfadeInFlight = false;
      _crossfadeInProgress = false;
      _transitionArmedAt = null;
      await ResonateDiagnostics.record('media3_crossfade_orchestration_failed', {
        'songId': currentSong?.id,
        'error': error.toString(),
      });
    }
  }

  /// Explicit crossfade requests use the same canonical Media3 executor as
  /// automatic transitions. There is intentionally no dual-player fallback.
  Future<bool> _performTrueCrossfade({
    required int milliseconds,
    String fadeType = 'linear',
  }) async {
    final session = _media3ProviderSession;
    if (session == null || !_media3ProviderSessionActive) return false;

    final outgoingSongId = currentSong?.id;
    try {
      _automaticCrossfadeInFlight = true;
      await _runMedia3AutomaticCrossfade();
      return currentSong?.id != outgoingSongId ||
          CrossfadeRuntime.nativeTransitionOwnsDecks(session.crossfadeStatus);
    } catch (error) {
      await ResonateDiagnostics.record('media3_manual_crossfade_failed', {
        'songId': outgoingSongId,
        'durationMs': milliseconds,
        'fadeType': fadeType,
        'error': error.toString(),
      });
      return false;
    } finally {
      if (!CrossfadeRuntime.nativeTransitionOwnsDecks(session.crossfadeStatus)) {
        _automaticCrossfadeInFlight = false;
        _crossfadeInProgress = false;
        _transitionArmedAt = null;
      }
    }
  }
}
