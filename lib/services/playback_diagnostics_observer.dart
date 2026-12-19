import 'dart:async';

import 'package:flutter/foundation.dart';

import '../providers/music_provider.dart';
import 'media3_provider_state_bridge.dart';
import 'playback_authority.dart';
import 'resonate_diagnostics.dart';
import 'resonate_dsp_pipeline.dart';

/// Watches app-level MusicProvider state and the canonical Media3 session.
/// Emphasizes silent-load / auto-next failures without observing a second player.
class PlaybackDiagnosticsObserver extends ChangeNotifier {
  final MusicProvider music;
  final PlaybackAuthority authority = PlaybackAuthority.instance;
  Timer? _heartbeat;
  StreamSubscription<Media3ProviderState>? _stateSub;
  Media3ProviderState _lastMedia3State = const Media3ProviderState.empty();

  bool _lastAppPlaying = false;
  bool _lastNativePlaying = false;
  String? _lastSongId;
  int _lastQueueIndex = -1;
  String _lastProcessingState = 'idle';
  bool _terminalRecoveryInFlight = false;
  DateTime? _lastMismatchAt;

  PlaybackDiagnosticsObserver({required this.music}) {
    music.addListener(_observeApp);
    _bindMedia3State();
    _heartbeat = Timer.periodic(const Duration(seconds: 4), (_) => _heartbeatTick());
    _observeApp();
  }

  String _processingState(Media3ProviderState state) {
    if (state.hasError) return 'error';
    if (state.isCompleted) return 'completed';
    if (state.isBuffering) return 'buffering';
    if (!state.isReady) {
      return state.currentSong == null ? 'idle' : 'loading';
    }
    if (state.currentSong == null) return 'idle';
    return 'ready';
  }

  void _bindMedia3State() {
    final session = music.media3PlaybackSession;
    if (session == null) return;
    _stateSub?.cancel();
    _stateSub = session.stateStream.listen(
      _onMedia3State,
      onError: (Object error, StackTrace stack) {
        unawaited(ResonateDiagnostics.record('media3_state_stream_error', {
          'error': error.toString(),
          'stack': stack.toString().length > 500
              ? stack.toString().substring(0, 500)
              : stack.toString(),
          'songId': music.currentSong?.id,
        }));
      },
    );
  }

  void _observeApp() {
    final state = _lastMedia3State;
    final songId = music.currentSong?.id;
    final nativePlaying = music.media3PlaybackSession?.isPlaying ?? music.isPlaying;
    final processingState = _processingState(state);
    final changed = _lastAppPlaying != music.isPlaying ||
        _lastNativePlaying != nativePlaying ||
        _lastSongId != songId ||
        _lastQueueIndex != music.queueIndex ||
        _lastProcessingState != processingState;
    if (!changed) return;

    final previousAppPlaying = _lastAppPlaying;
    final previousNativePlaying = _lastNativePlaying;
    final previousSongId = _lastSongId;

    _lastAppPlaying = music.isPlaying;
    _lastNativePlaying = nativePlaying;
    _lastSongId = songId;
    _lastQueueIndex = music.queueIndex;
    _lastProcessingState = processingState;

    unawaited(_writeSnapshot(
      stage: 'app_state_changed',
      state: state,
      extra: {
        'previousAppPlaying': previousAppPlaying,
        'previousNativePlaying': previousNativePlaying,
        'previousSongId': previousSongId,
      },
    ));

    _maybeFlagMismatch(state);
    _maybeTerminalRecovery(state);
  }

  void _onMedia3State(Media3ProviderState state) {
    _lastMedia3State = state;
    final nativePlaying = state.isPlaying;
    final processingState = _processingState(state);
    final changed = _lastNativePlaying != nativePlaying ||
        _lastProcessingState != processingState;
    if (!changed) return;

    final previousNative = _lastNativePlaying;
    final previousProcessing = _lastProcessingState;
    _lastNativePlaying = nativePlaying;
    _lastProcessingState = processingState;

    unawaited(_writeSnapshot(
      stage: 'native_state_changed',
      state: state,
      extra: {
        'previousNativePlaying': previousNative,
        'previousProcessingState': previousProcessing,
      },
    ));

    _maybeFlagMismatch(state);
    _maybeTerminalRecovery(state);
  }

  void _maybeFlagMismatch(Media3ProviderState state) {
    // App or user wants audio, Media3 is silent, and the native session is not
    // loading/buffering or reporting a terminal state.
    final wants = music.isPlaying;
    final silent = !state.isPlaying &&
        !state.isBuffering &&
        state.isReady &&
        !state.isCompleted;
    if (!wants || !silent || music.currentSong == null) return;

    final now = DateTime.now();
    if (_lastMismatchAt != null &&
        now.difference(_lastMismatchAt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastMismatchAt = now;

    unawaited(_writeSnapshot(
      stage: 'want_play_native_silent',
      state: state,
      extra: const {
        'hint': 'app_isPlaying_true_but_media3_is_playing_false',
      },
    ));
  }

  void _maybeTerminalRecovery(Media3ProviderState state) {
    if (!state.isCompleted) return;
    final upcoming = music.queue.length - music.queueIndex - 1;
    if (upcoming <= 0 && music.repeatMode.name == 'off') return;

    _scheduleTerminalRecovery(
      expectedSongId: music.currentSong?.id,
      expectedQueueIndex: music.queueIndex,
      expectedIntent: authority.userGeneration,
      processingState: _processingState(state),
    );
  }

  void _scheduleTerminalRecovery({
    required String? expectedSongId,
    required int expectedQueueIndex,
    required int expectedIntent,
    required String processingState,
  }) {
    if (_terminalRecoveryInFlight) return;
    _terminalRecoveryInFlight = true;
    unawaited(() async {
      try {
        // Give the normal completion path time to advance first.
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (music.currentSong?.id != expectedSongId) return;
        if (music.queueIndex != expectedQueueIndex) return;
        final upcoming = music.queue.length - music.queueIndex - 1;
        if (upcoming <= 0 && music.repeatMode.name == 'off') return;
        // Still stuck on the completed Media3 item with upcoming songs.
        if (music.media3PlaybackSession?.isCompleted != true) return;

        await ResonateDiagnostics.recordPlaybackCheckpoint(
          stage: 'terminal_recovery_attempt',
          source: 'diagnostics_recovery',
          command: 'next',
          songId: expectedSongId,
          songTitle: music.currentSong?.title,
          positionMs: music.currentPosition.inMilliseconds,
          durationMs: (music.currentDuration ?? music.currentSong?.duration)?.inMilliseconds,
          playing: music.isPlaying,
          processingState: _processingState(_lastMedia3State),
          queueIndex: music.queueIndex,
          queueLength: music.queue.length,
          upcomingCount: upcoming,
          shuffle: music.shuffleEnabled,
          repeatMode: music.repeatMode.name,
          crossfadeEnabled: music.crossfadeEnabled,
          transitionInProgress: music.transitionInProgress,
          engine: authority.engineLabel(music),
          intentToken: expectedIntent,
          extra: {'reason': processingState, 'expectedSongId': expectedSongId},
        );

        await music.nextSong(source: 'diagnostics_recovery');

        await ResonateDiagnostics.recordPlaybackCheckpoint(
          stage: 'terminal_recovery_result',
          source: 'diagnostics_recovery',
          command: 'next',
          songId: music.currentSong?.id,
          songTitle: music.currentSong?.title,
          positionMs: music.currentPosition.inMilliseconds,
          durationMs: (music.currentDuration ?? music.currentSong?.duration)?.inMilliseconds,
          playing: music.isPlaying,
          processingState: _processingState(_lastMedia3State),
          queueIndex: music.queueIndex,
          queueLength: music.queue.length,
          upcomingCount: music.queue.length - music.queueIndex - 1,
          shuffle: music.shuffleEnabled,
          repeatMode: music.repeatMode.name,
          crossfadeEnabled: music.crossfadeEnabled,
          transitionInProgress: music.transitionInProgress,
          engine: authority.engineLabel(music),
          intentToken: authority.userGeneration,
          extra: {
            'recoveredFromSongId': expectedSongId,
            'nativePlaying': music.media3PlaybackSession?.isPlaying ?? false,
          },
        );
      } catch (error, stack) {
        await ResonateDiagnostics.record('terminal_recovery_failed', {
          'songId': expectedSongId,
          'queueIndex': expectedQueueIndex,
          'error': error.toString(),
          'stack': stack.toString(),
        });
      } finally {
        _terminalRecoveryInFlight = false;
      }
    }());
  }

  void _heartbeatTick() {
    final state = _lastMedia3State;
    if (music.currentSong == null &&
        !music.isPlaying &&
        _processingState(state) == 'idle') {
      return;
    }
    unawaited(_writeSnapshot(
      stage: 'heartbeat',
      state: state,
      includeDspStatus: true,
    ));
    _maybeFlagMismatch(state);
  }

  Future<void> _writeSnapshot({
    required String stage,
    required Media3ProviderState state,
    Map<String, dynamic> extra = const {},
    bool includeDspStatus = false,
  }) async {
    final dspStatus = includeDspStatus
        ? await ResonateNativeDspBridge.readDiagnosticsStatus()
        : null;
    final song = music.currentSong;
    await ResonateDiagnostics.recordPlayerSnapshot(
      stage: stage,
      command: authority.lastCommand,
      source: authority.lastSource,
      songId: song?.id,
      songTitle: song?.title,
      filePath: song?.filePath,
      positionMs: music.currentPosition.inMilliseconds,
      durationMs: (music.currentDuration ?? song?.duration)?.inMilliseconds,
      appIsPlaying: music.isPlaying,
      nativePlaying: state.isPlaying,
      userWantsPlaying: music.isPlaying,
      processingState: _processingState(state),
      queueIndex: music.queueIndex,
      queueLength: music.queue.length,
      androidAudioSessionId: state.audioSessionId,
      intentToken: authority.userGeneration,
      engine: authority.engineLabel(music),
      extra: {
        ...extra,
        'bufferedPositionMs': state.bufferedPosition.inMilliseconds,
        'playerVolume': state.volume,
        'appVolume': music.volume,
        'activeDeckId': state.activeDeckId,
        if (dspStatus != null) 'dspLiveStatus': dspStatus,
      },
    );
  }

  @override
  void dispose() {
    music.removeListener(_observeApp);
    _heartbeat?.cancel();
    _stateSub?.cancel();
    super.dispose();
  }
}
