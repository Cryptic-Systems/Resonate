import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/models/dj_analysis.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/playback/queue_store.dart';
import 'package:resonate/playback/playback_control_arbiter.dart';
import 'package:resonate/providers/music_provider.dart';
import 'package:resonate/playback/crossfade_orchestrator.dart';
import 'package:resonate/providers/crossfade_provider.dart';
import 'package:resonate/providers/playback_features_provider.dart';
import 'package:resonate/services/playback_backend.dart';
import 'package:resonate/services/playback_engine_session.dart';
import 'package:resonate/services/media3_provider_state_bridge.dart';
import 'package:resonate/services/dj_analysis_service.dart';
import 'package:resonate/services/voice_cue_service.dart';

Song _song(String id) => Song(
      id: id,
      title: id,
      artist: 'Artist',
      album: 'Album',
      filePath: '/music/$id.mp3',
      duration: const Duration(minutes: 3),
      dateAdded: DateTime.utc(2026, 1, 1),
    );

class _FakeDspAnalysisService extends DjAnalysisService {
  _FakeDspAnalysisService(this.profile);

  final DjTrackProfile profile;

  @override
  Future<DjTrackProfile?> getProfile(String songId) async =>
      profile.songId == songId ? profile : null;
}


Media3ProviderState _state({
  required Song song,
  required int queueIndex,
  bool playing = false,
  bool buffering = false,
  bool completed = false,
  bool auxiliarySoundPlaying = false,
  bool voiceCuePlaying = false,
  bool playWhenReady = false,
  Duration position = Duration.zero,
  String activeDeckId = 'A',
  String crossfadeStatus = 'idle',
  String repeatMode = 'off',
}) => Media3ProviderState(
      currentSong: song,
      queueIndex: queueIndex,
      isPlaying: playing,
      position: position,
      bufferedPosition: position,
      isBuffering: buffering,
      isCompleted: completed,
      auxiliarySoundPlaying: auxiliarySoundPlaying,
      voiceCuePlaying: voiceCuePlaying,
      duration: song.duration,
      connected: true,
      isReady: true,
      playWhenReady: playWhenReady,
      mediaId: song.id,
      queueLength: queueIndex + 1,
      volume: 1.0,
      activeDeckId: activeDeckId,
      crossfadeStatus: crossfadeStatus,
      repeatMode: repeatMode,
      hasError: false,
      error: null,
    );

class _FakePlaybackSession implements PlaybackEngineSession, PlaybackStandbyCueBackend, PlaybackDjDeckSession, PlaybackStateRefreshSession, PlaybackNativeQueueSnapshotSession, PlaybackAuxiliaryEffectsBackend, PlaybackVoiceCueBackend {
  _FakePlaybackSession({bool synchronousStates = false})
      : states = StreamController<Media3ProviderState>.broadcast(
          sync: synchronousStates,
        );

  final StreamController<int?> audioSessions =
      StreamController<int?>.broadcast();
  final List<String> calls = <String>[];
  final StreamController<Media3ProviderState> states;
  final StreamController<Duration?> durations =
      StreamController<Duration?>.broadcast();
  List<Song> queue = <Song>[];
  int? loadedIndex;
  PlaybackQueueRepeatMode? repeatModeSet;
  bool? shuffleModeSet;
  double? volumeSet;
  bool? focusHandling;
  Completer<void>? focusEnableGate;
  Completer<void>? startGate;
  Completer<void>? repeatModeGate;
  int repeatModeCallCount = 0;
  int? repeatModeGateOnCall;
  Map<String, double?>? gainFactors;
  Song? preloadedSong;
  int? preloadedIndex;
  Duration? preloadedStartPosition;
  Duration? crossfadeDuration;
  (double, double)? deckSpeeds;
  bool disposed = false;
  String? nativeMediaIdValue;
  bool hasNativeQueueValue = false;
  bool throwOnCrossfade = false;
  Completer<void>? djCrossfaderGate;
  Completer<void>? djDeckCommandGate;
  bool throwOnPreloadNext = false;
  bool throwOnDeckSpeedOnce = false;
  bool throwOnPromotedDeckSpeedResetOnce = false;
  int cancelledTransitionSpeedResetCount = 0;
  bool throwOnClearDeckEqOverlay = false;
  bool throwOnClearDjDeckOnce = false;
  bool throwOnDisableDjModeOnce = false;
  bool deferLoadQueueState = false;
  Completer<void>? cancelCrossfadeGate;
  Completer<void>? crossfadeGate;
  Completer<void>? pauseGate;
  Completer<void>? previousGate;
  Completer<void>? stopGate;
  Completer<void>? deckSpeedResetGate;
  Completer<void>? preloadNextGate;
  bool crossfadeCancelled = false;
  bool delayActiveDeckPromotion = false;
  Song? currentSongValue;
  int? queueIndexValue;
  bool playingValue = false;
  bool stalePauseSnapshotOnPause = false;
  bool? stalePauseReportedPlayingValue;
  bool readyValue = true;
  bool completedValue = false;
  String crossfadeStatusValue = 'idle';
  bool emitIncomingErrorOnCrossfade = false;
  String activeDeckIdValue = 'A';
  Duration positionValue = Duration.zero;
  Duration? durationValue;
  double playbackSpeedValue = 1.0;
  bool djDualDeckModeValue = false;
  final Map<String, List<Song>> djDeckQueues = <String, List<Song>>{};

  @override
  Stream<int?> get audioSessionIdStream => audioSessions.stream;
  @override
  String? get nativeMediaId => nativeMediaIdValue;
  @override
  bool get hasNativeQueue => hasNativeQueueValue;
  @override
  Song? get currentSong => currentSongValue;
  @override
  int? get queueIndex => queueIndexValue;
  @override
  bool get isPlaying => stalePauseReportedPlayingValue ?? playingValue;
  @override
  Duration get position => positionValue;
  @override
  Duration get bufferedPosition => positionValue;
  @override
  Duration? get duration => durationValue;
  @override
  bool get isBuffering => false;
  @override
  String get crossfadeStatus => crossfadeStatusValue;
  @override
  bool get isCompleted => completedValue;
  @override
  bool get isReady => readyValue;
  @override
  bool get hasError => false;
  @override
  String? get error => null;
  @override
  double get volume => volumeSet ?? 1.0;
  @override
  double get playbackSpeed => playbackSpeedValue;
  @override
  PlaybackQueueRepeatMode get repeatMode => repeatModeSet ?? PlaybackQueueRepeatMode.off;
  @override
  bool get shuffleModeEnabled => shuffleModeSet ?? false;

  @override
  Stream<Media3ProviderState> get stateStream => states.stream;
  @override
  Stream<Duration?> get durationStream => durations.stream;

  @override
  Future<void> playVoiceCueSound(Uri uri, {double volume = 1.0}) async {
    calls.add('voice:play:${uri.toString()}:$volume');
  }

  @override
  Future<void> stopVoiceCueSound() async {
    calls.add('voice:stop');
  }

  @override
  Future<void> playAuxiliarySound(
    Uri uri, {
    required double volume,
    Duration startPosition = Duration.zero,
    Duration? endPosition,
  }) async {
    calls.add('auxiliary:play:${uri.toString()}:$volume');
  }

  @override
  Future<void> setAuxiliarySoundVolume(double volume) async {
    calls.add('auxiliary:volume:$volume');
  }

  @override
  Future<void> stopAuxiliarySound() async {
    calls.add('auxiliary:stop');
  }

  @override
  Future<void> start() async {
    calls.add('start');
    final gate = startGate;
    if (gate != null) {
      startGate = null;
      await gate.future;
    }
  }

  @override
  Future<void> setAudioFocusHandling(
    bool? enabled, {
    bool automationEnabled = true,
    int level = 2,
  }) async {
    calls.add('focus:$enabled');
    if (enabled == true && focusEnableGate != null) {
      final gate = focusEnableGate!;
      focusEnableGate = null;
      await gate.future;
    }
    if (enabled != null) focusHandling = enabled;
  }

  @override
  Future<void> loadQueue(List<Song> songs, {int startIndex = 0}) async {
    queue = List<Song>.of(songs);
    loadedIndex = startIndex;
    if (!deferLoadQueueState) {
      currentSongValue = songs.isEmpty ? null : songs[startIndex];
      queueIndexValue = songs.isEmpty ? null : startIndex;
      durationValue = currentSongValue?.duration;
      positionValue = Duration.zero;
    }
    calls.add('loadQueue');
  }

  @override
  Future<void> play() async { playingValue = true; stalePauseReportedPlayingValue = null; completedValue = false; calls.add('play'); }
  @override
  Future<void> setPlaybackSpeed(double speed) async {
    playbackSpeedValue = speed;
    calls.add('speed:$speed');
  }
  @override
  Future<void> pause() async {
    calls.add('pause');
    final gate = pauseGate;
    if (gate != null) {
      pauseGate = null;
      calls.add('pause_waiting');
      await gate.future;
    }
    final wasPlaying = playingValue;
    playingValue = false;
    if (stalePauseSnapshotOnPause && wasPlaying) {
      stalePauseReportedPlayingValue = true;
    } else {
      stalePauseReportedPlayingValue = null;
    }
  }
  @override
  Future<void> refreshState() async {
    // Only the stale-snapshot scenario needs an explicit native refresh.
    if (stalePauseReportedPlayingValue == null) return;
    calls.add('refreshState');
    stalePauseReportedPlayingValue = null;
    final song = currentSongValue;
    final index = queueIndexValue;
    if (song != null && index != null) {
      states.add(_state(
        song: song,
        queueIndex: index,
        playing: playingValue,
        position: positionValue,
        playWhenReady: playingValue,
        activeDeckId: activeDeckIdValue,
        crossfadeStatus: crossfadeStatusValue,
        repeatMode: repeatModeSet?.nativeValue ?? 'off',
      ));
    }
  }
  @override
  Future<void> stop() async {
    calls.add('stop');
    final gate = stopGate;
    if (gate != null) {
      stopGate = null;
      calls.add('stop_waiting');
      await gate.future;
    }
    playingValue = false;
    stalePauseReportedPlayingValue = null;
  }
  @override
  Future<void> seek(Duration position) async { positionValue = position; calls.add('seek:${position.inMilliseconds}'); }
  @override
  Future<void> next() async { if (queueIndexValue != null && queueIndexValue! < queue.length - 1) { queueIndexValue = queueIndexValue! + 1; currentSongValue = queue[queueIndexValue!]; } calls.add('next'); }
  @override
  Future<void> previous() async {
    calls.add('previous');
    final gate = previousGate;
    if (gate != null) {
      previousGate = null;
      calls.add('previous_waiting');
      await gate.future;
    }
    if (queueIndexValue != null && queueIndexValue! > 0) {
      queueIndexValue = queueIndexValue! - 1;
      currentSongValue = queue[queueIndexValue!];
    }
  }
  @override
  Future<void> synchronizeQueue(List<Song> songs) async { queue = List<Song>.of(songs); calls.add('synchronizeQueue'); }

  @override
  Future<void> clearQueue() async {
    queue = <Song>[];
    loadedIndex = null;
    calls.add('clearQueue');
  }

  @override
  Future<void> setRepeatMode(PlaybackQueueRepeatMode mode) async {
    calls.add('repeat:${mode.nativeValue}');
    repeatModeCallCount++;
    final gate = repeatModeGate;
    if (gate != null &&
        (repeatModeGateOnCall == null ||
            repeatModeCallCount >= repeatModeGateOnCall!)) {
      repeatModeGate = null;
      repeatModeGateOnCall = null;
      await gate.future;
    }
    repeatModeSet = mode;
  }

  @override
  Future<void> setShuffleMode(bool enabled) async {
    shuffleModeSet = enabled;
    calls.add('shuffle:$enabled');
  }

  @override
  Future<void> setGainFactors({double? trackLevel, double? preamp, double? sleepFade, double? focusDuck}) async {
    gainFactors = <String, double?>{'trackLevel': trackLevel, 'preamp': preamp, 'sleepFade': sleepFade, 'focusDuck': focusDuck};
    calls.add('gainFactors');
  }

  @override
  Future<void> setVolume(double value) async {
    volumeSet = value;
    calls.add('volume:$value');
  }

  @override
  Future<void> setDeckPlaybackSpeeds({
    required double activeSpeed,
    required double standbySpeed,
  }) async {
    if (throwOnPromotedDeckSpeedResetOnce &&
        crossfadeStatusValue == 'completed' &&
        queueIndexValue == 1 &&
        activeSpeed == 1.0 &&
        standbySpeed == 1.0) {
      throwOnPromotedDeckSpeedResetOnce = false;
      positionValue = const Duration(seconds: 17);
      calls.add('deckSpeeds:promoted_reset_failure');
      throw StateError('simulated post-promotion deck reset failure');
    }
    if (throwOnDeckSpeedOnce) {
      throwOnDeckSpeedOnce = false;
      // Simulate a native command that partially changes both deck rates
      // before reporting failure to Flutter.
      deckSpeeds = (1.04, 0.96);
      calls.add('deckSpeeds:partial_failure');
      throw StateError('simulated partial deck speed update');
    }
    if (activeSpeed == 1.0 &&
        standbySpeed == 1.0 &&
        crossfadeStatusValue == 'completed' &&
        queueIndexValue == 1 &&
        deckSpeedResetGate != null) {
      final gate = deckSpeedResetGate!;
      deckSpeedResetGate = null;
      calls.add('deckSpeeds:reset_waiting');
      await gate.future;
    }
    if (crossfadeStatusValue == 'cancelled' &&
        activeSpeed == playbackSpeedValue &&
        standbySpeed == playbackSpeedValue) {
      cancelledTransitionSpeedResetCount++;
    }
    deckSpeeds = (activeSpeed, standbySpeed);
    calls.add('deckSpeeds:${activeSpeed}:${standbySpeed}');
  }

  @override
  Future<void> preloadNext(
    Song song, {
    int? queueIndex,
    Duration startPosition = Duration.zero,
  }) async {
    calls.add('preloadNext:${song.id}:${queueIndex}:${startPosition.inMilliseconds}');
    if (throwOnPreloadNext) {
      throw StateError('simulated standby preload failure');
    }
    preloadedSong = song;
    preloadedIndex = queueIndex;
    preloadedStartPosition = startPosition;
    await preloadNextGate?.future;
    calls.add('preloadNext:settled');
    crossfadeStatusValue = 'ready';
  }

  @override
  Future<void> seekStandby({
    required Duration position,
    required String expectedMediaId,
    required int expectedQueueIndex,
  }) async {
    calls.add('seekStandby:${position.inMilliseconds}:$expectedMediaId:$expectedQueueIndex');
    if (crossfadeStatusValue != 'ready' ||
        preloadedSong?.id != expectedMediaId ||
        preloadedIndex != expectedQueueIndex) {
      throw StateError('simulated standby identity mismatch');
    }
    preloadedStartPosition = position;
  }

  @override
  Future<void> crossfade({required Duration duration}) async {
    if (emitIncomingErrorOnCrossfade) {
      crossfadeStatusValue = 'incoming_error';
      calls.add('crossfade:incoming_error');
      final current = currentSongValue;
      final index = queueIndexValue;
      if (current != null && index != null) {
        states.add(_state(
          song: current,
          queueIndex: index,
          playing: true,
          position: positionValue,
          playWhenReady: true,
          activeDeckId: activeDeckIdValue,
          crossfadeStatus: crossfadeStatusValue,
        ));
      }
      return;
    }
    if (throwOnCrossfade) {
      calls.add('crossfade:failed');
      throw StateError('simulated native crossfade failure');
    }
    crossfadeCancelled = false;
    crossfadeDuration = duration;
    calls.add('crossfade:${duration.inMilliseconds}');
    await crossfadeGate?.future;
    if (crossfadeCancelled) {
      crossfadeStatusValue = 'cancelled';
      return;
    }
    final index = preloadedIndex;
    if (index != null && index >= 0 && index < queue.length) {
      currentSongValue = queue[index];
      queueIndexValue = index;
      positionValue = preloadedStartPosition ?? Duration.zero;
      playingValue = true;
      completedValue = false;
      durationValue = currentSongValue?.duration;
      crossfadeStatusValue = 'completed';
      states.add(_state(
        song: currentSongValue!,
        queueIndex: index,
        playing: true,
        position: positionValue,
        playWhenReady: true,
        activeDeckId: activeDeckIdValue,
        crossfadeStatus: crossfadeStatusValue,
      ));
      if (delayActiveDeckPromotion) {
        // Model native publication ordering: incoming identity can be visible
        // before the physical active-deck snapshot catches up.
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      activeDeckIdValue = activeDeckIdValue == 'A' ? 'B' : 'A';
      // Always publish the authoritative deck-role swap. When delay is
      // enabled, the earlier event deliberately models the short window in
      // which the incoming media identity is visible before deck ownership;
      // this second event closes that window for every fake-session test.
      states.add(_state(
        song: currentSongValue!,
        queueIndex: index,
        playing: true,
        position: positionValue,
        playWhenReady: true,
        activeDeckId: activeDeckIdValue,
        crossfadeStatus: crossfadeStatusValue,
      ));
    }
  }

  @override
  Future<void> setDeckEqOverlay({
    required String deck,
    required List<double> centersHz,
    required List<double> gainsDb,
  }) async {
    calls.add('setDeckEqOverlay:$deck');
  }

  @override
  Future<void> clearDeckEqOverlay({required String deck}) async {
    calls.add('clearDeckEqOverlay:$deck');
    if (throwOnClearDeckEqOverlay) {
      throw StateError('simulated standby overlay cleanup failure');
    }
  }

  @override
  Future<void> cancelCrossfade() async {
    calls.add('cancelCrossfade');
    crossfadeCancelled = true;
    crossfadeStatusValue = 'cancelled';
    final gate = cancelCrossfadeGate;
    if (gate != null) {
      calls.add('cancelCrossfade_waiting');
      await gate.future;
    }
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    calls.add('dispose');
  }

  @override
  Future<void> enableDjDualDeckMode() async {
    djDualDeckModeValue = true;
    calls.add('enableDjDualDeckMode');
  }

  @override
  Future<void> disableDjDualDeckMode() async {
    calls.add('disableDjDualDeckMode');
    if (throwOnDisableDjModeOnce) {
      throwOnDisableDjModeOnce = false;
      throw StateError('simulated DJ mode teardown failure');
    }
    djDualDeckModeValue = false;
  }

  @override
  Future<void> setDjCrossfader(double position) async {
    calls.add('setDjCrossfader:$position');
    final gate = djCrossfaderGate;
    if (gate != null) {
      djCrossfaderGate = null;
      await gate.future;
    }
  }

  @override
  Future<void> setDjDeckChannelGain({required String deckId, required double gain}) async {
    calls.add('setDjDeckChannelGain:$deckId:$gain');
  }

  @override
  Future<void> setDjDeckEq({
    required String deckId,
    required List<double> gainsDb,
  }) async {
    calls.add('setDjDeckEq:$deckId:${gainsDb.join(',')}');
  }

  @override
  Future<void> clearDjDeckEq({required String deckId}) async {
    calls.add('clearDjDeckEq:$deckId');
  }

  @override
  Future<void> loadDjDeck(String deckId, List<Song> songs, {int startIndex = 0}) async {
    calls.add('loadDjDeck:$deckId');
    final gate = djDeckCommandGate;
    if (gate != null) {
      djDeckCommandGate = null;
      await gate.future;
    }
    djDeckQueues[deckId] = List<Song>.of(songs);
  }

  @override
  Future<void> playDjDeck(String deckId) async {
    calls.add('playDjDeck:$deckId');
  }

  @override
  Future<void> pauseDjDeck(String deckId) async {
    calls.add('pauseDjDeck:$deckId');
  }

  @override
  Future<void> clearDjDeck(String deckId) async {
    calls.add('clearDjDeck:$deckId');
    if (throwOnClearDjDeckOnce) {
      throwOnClearDjDeckOnce = false;
      throw StateError('simulated DJ deck cleanup failure');
    }
    djDeckQueues.remove(deckId);
  }

  @override
  Future<void> setDjDeckPlaybackParameters({
    required String deckId,
    required double speed,
    required double pitch,
  }) async {
    calls.add('setDjDeckPlaybackParameters:$deckId:$speed:$pitch');
  }

  @override
  Future<void> seekDjDeck({
    required String deckId,
    required Duration position,
    required String expectedMediaId,
  }) async {
    calls.add('seekDjDeck:$deckId:${position.inMilliseconds}:$expectedMediaId');
  }

  @override
  Future<void> setDjDeckLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required String expectedMediaId,
  }) async {
    calls.add('setDjDeckLoopRange:$deckId:${start.inMilliseconds}:${end.inMilliseconds}:$expectedMediaId');
  }

  @override
  Future<void> clearDjDeckLoop({required String deckId}) async {
    calls.add('clearDjDeckLoop:$deckId');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  // These provider tests exercise Media3 transport, not native just_audio
  // output. Keep optional voice cues disabled so the test isolate does not
  // attempt to initialize an Android audio plugin it does not register.
  unawaited(VoiceCueService.instance.setEnabled(false));

  group('MusicProvider Media3 session preparation', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      // Native communication-state checks fail closed in production. Most
      // provider tests model an ordinary non-call state, so explicitly mock
      // the platform answer instead of relying on MissingPluginException.
      const communicationChannel =
          MethodChannel('com.aetherion.resonate/media_store');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(communicationChannel, (call) async {
        if (call.method == 'isCommunicationActive') return false;
        return null;
      });
    });

    test('applies cached volume normalization for the current Media3 track', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'normalization_enabled': true,
        'target_loudness': -14.0,
        'loudness_scan_v1_first': '1|-14.0|-10.0|-1.0|-6.0|1024|2026-11-17T00:00:00.000Z',
      });
      final session = _FakePlaybackSession();
      final music = MusicProvider(media3ProviderSession: session);
      await music.prepareMedia3ProviderSession();
      final features = PlaybackFeaturesProvider(music: music);
      await features.ready;
      final first = _song('first');
      await music.playSong(first, queue: <Song>[first]);
      expect(session.calls, contains('play'));
      for (var attempt = 0; attempt < 20; attempt++) {
        if ((session.gainFactors?['trackLevel'] ?? 1.0) < 0.9) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.gainFactors?['trackLevel'], closeTo(0.501187, 0.0001));
      features.dispose();
      music.dispose();
      await session.states.close();
      await session.audioSessions.close();
    });

    test('coalesces live pitch drags and flushes the final value without pausing', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final session = _PitchCapableFakePlaybackSession();
      session.playingValue = true;
      final music = MusicProvider(media3ProviderSession: session);
      await music.prepareMedia3ProviderSession();
      final features = PlaybackFeaturesProvider(music: music);
      await features.ready;
      session.calls.clear();

      await features.setPitch(0.52);
      await Future<void>.delayed(const Duration(milliseconds: 65));
      expect(session.pitchValue, closeTo(0.52, 0.0001),
          reason: 'Pitch should update during the drag, not only on release.');
      await features.setPitch(0.61);
      await features.setPitch(0.74);
      await features.finishPitchChange();

      expect(session.pitchValue, closeTo(0.74, 0.0001));
      expect(session.calls.where((call) => call.startsWith('pitch:')).toList(),
          <String>['pitch:0.52', 'pitch:0.74']);
      expect(session.isPlaying, isTrue,
          reason: 'Pitch changes must not alter the playback transport state.');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('playback_pitch'), closeTo(0.74, 0.0001));

      features.dispose();
      music.dispose();
      await session.states.close();
      await session.audioSessions.close();
    });

    test('applies the selected track cached leveling trim before Media3 playback', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'audio_leveling_enabled_v1': true,
        'audio_leveling_target_rms_dbfs_v1': -18.0,
        'loudness_scan_v1_first': '1|-18.0|-12.0|-2.0|-6.0|1024|2026-11-17T00:00:00.000Z',
      });
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      await provider.prepareMedia3ProviderSession();
      final first = _song('first');

      await provider.playSong(first, queue: <Song>[first]);

      expect(session.calls, contains('play'));
      expect(session.gainFactors?['trackLevel'], closeTo(0.501187, 0.0001));
      expect(session.calls.indexOf('gainFactors'), lessThan(session.calls.indexOf('play')));
      provider.dispose();
      await session.states.close();
      await session.audioSessions.close();
    });

    test('restores saved speed and pitch before Media3 takes focus ownership', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'playback_speed': 1.35,
        'playback_pitch': 1.15,
      });
      final session = _PitchCapableFakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);

      await provider.prepareMedia3ProviderSession();

      expect(session.playbackSpeedValue, 1.35);
      expect(session.pitchValue, 1.15);
      final focusHandoff = session.calls.indexOf('focus:false');
      expect(session.calls.indexOf('speed:1.35'), lessThan(focusHandoff));
      expect(session.calls.indexOf('pitch:1.15'), lessThan(focusHandoff));
      expect(provider.debugLegacyEngineConstructed, isFalse);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('publishes active Media3 audio session without constructing legacy players', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final publishedIds = <int>[];
      provider.onAndroidSession = publishedIds.add;

      try {
        await provider.prepareMedia3ProviderSession();
        session.audioSessions.add(4321);
        await Future<void>.delayed(Duration.zero);

        expect(provider.activeAudioSessionId, 4321);
        expect(publishedIds, <int>[4321]);
        expect(provider.debugLegacyEngineConstructed, isFalse);
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('disabling DJ automation preserves the user playback speed', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);

      await provider.setPlaybackSpeedForFeatures(1.3);
      provider.configureDjMode(
        beatAlignActive: true,
        tempoMatchActive: true,
      );
      provider.configureDjMode(
        beatAlignActive: false,
        tempoMatchActive: false,
      );

      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('deckSpeeds:1.3:1.3');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.deckSpeeds, (1.3, 1.3),
          reason: 'DJ recovery must remove temporary tempo offsets without erasing the user speed setting.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('mode policy changes without Media3 do not access retired playback decks', () async {
      final provider = MusicProvider();

      await provider.setShuffleEnabled(true);
      expect(provider.shuffleEnabled, isTrue);
      expect(provider.debugLegacyEngineConstructed, isFalse);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    test('provider has no legacy playback engine ownership', () async {
      final provider = MusicProvider();

      expect(provider.debugActiveEngineIsA, isTrue);
      expect(provider.debugLegacyEngineConstructed, isFalse);
      expect(provider.media3PlaybackSession, isNull);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    test('duration stream follows the injected Media3 session', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final observed = <Duration?>[];
      final subscription = provider.durationStream.listen(observed.add);

      session.durations.add(const Duration(minutes: 3));
      await Future<void>.delayed(Duration.zero);

      expect(observed, <Duration?>[const Duration(minutes: 3)]);

      await subscription.cancel();
      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.durations.close();
      await session.audioSessions.close();
      await session.states.close();
    });

    test('constructing a Media3 provider does not construct legacy engines', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);

      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'An injected Media3 session owns playback and must not allocate legacy just_audio decks.');
      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('mode policy changes during Media3 startup never construct legacy engines', () async {
      final session = _FakePlaybackSession();
      final startGate = Completer<void>();
      session.startGate = startGate;
      final provider = MusicProvider(media3ProviderSession: session);

      final preparing = provider.prepareMedia3ProviderSession();
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('start');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(session.calls, contains('start'));
      expect(provider.media3ProviderSessionActive, isFalse);

      // A Mode boundary triggers native loop/shuffle reconciliation. While
      // startup is pending, that reconciliation must defer to the injected
      // session rather than probing lazy legacy AudioPlayer getters.
      provider.applyModePlaybackPolicy(
        crossfadeAllowed: false,
        shuffleAllowed: false,
        preciseResume: false,
      );
      await Future<void>.delayed(Duration.zero);
      expect(provider.debugLegacyEngineConstructed, isFalse);

      startGate.complete();
      await preparing;
      expect(provider.media3ProviderSessionActive, isTrue);
      expect(provider.debugLegacyEngineConstructed, isFalse);
      expect(session.calls, contains('shuffle:false'));

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('disposing during Media3 startup aborts the remaining handoff', () async {
      final session = _FakePlaybackSession();
      final startGate = Completer<void>();
      session.startGate = startGate;
      final provider = MusicProvider(media3ProviderSession: session);

      final preparing = provider.prepareMedia3ProviderSession();
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('start');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(session.calls, contains('start'));

      provider.dispose();
      startGate.complete();
      await expectLater(preparing, throwsStateError);

      expect(session.calls, isNot(contains('focus:true')),
          reason: 'A disposed provider must not reclaim audio focus.');
      expect(session.calls, isNot(contains('shuffle:false')),
          reason: 'A disposed provider must not continue configuring the handoff.');
      for (var attempt = 0; attempt < 20 && !session.disposed; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(session.disposed, isTrue);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('play pause toggle stays on the injected session while native startup is pending', () async {
      final session = _FakePlaybackSession();
      final startGate = Completer<void>();
      session.startGate = startGate;
      final provider = MusicProvider(media3ProviderSession: session);

      final toggling = provider.togglePlayPause();
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('start');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      expect(session.calls, contains('start'),
          reason: 'The toggle should activate the injected Media3 session.');
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'A pending native start must never probe or construct just_audio players.');

      startGate.complete();
      await toggling;

      expect(session.calls, contains('play'));
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'Completing the native start must keep Media3 as the sole transport.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('playback feature settings without Media3 do not construct legacy decks', () async {
      final provider = MusicProvider();

      await provider.setPlaybackSpeedForFeatures(1.35);
      await provider.setPlaybackPitchForFeatures(1.1);
      await provider.setNormalizationForFeatures(
        targetGainMillibels: -350,
        enabled: true,
        trackLevel: 0.82,
      );

      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'Restored speed, pitch and normalization preferences must not allocate retired just_audio players.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    test('startup settings barrier holds feature activation until restoration completes', () async {
      final session = _PitchCapableFakePlaybackSession();
      final provider = MusicProvider(
        media3ProviderSession: session,
        deferMedia3UntilSettingsReady: true,
      );
      final settingsReady = Completer<void>();
      provider.setStartupSettingsReady(settingsReady.future);

      await provider.setPlaybackSpeedForFeatures(1.4);
      expect(provider.media3ProviderSessionActive, isFalse);

      settingsReady.complete();
      // Let the barrier's completion continuation publish readiness first.
      await Future<void>.delayed(Duration.zero);
      await provider.setPlaybackSpeedForFeatures(1.4);
      expect(provider.media3ProviderSessionActive, isTrue);
      expect(session.playbackSpeedValue, 1.4);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('playback feature changes activate and remain on injected Media3', () async {
      final session = _PitchCapableFakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);

      await provider.setPlaybackSpeedForFeatures(1.4);
      await provider.setPlaybackPitchForFeatures(1.1);
      await provider.setNormalizationForFeatures(
        targetGainMillibels: -350,
        enabled: true,
        trackLevel: 0.82,
      );

      expect(provider.media3ProviderSessionActive, isTrue);
      expect(session.playbackSpeedValue, 1.4);
      expect(session.pitchValue, 1.1);
      expect(session.gainFactors?['trackLevel'], 0.82);
      expect(session.calls, contains('speed:1.4'));
      expect(session.calls, contains('pitch:1.1'));
      expect(session.calls, contains('gainFactors'));
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'Feature changes must activate the injected session, not construct just_audio.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('pause refreshes Media3 state before reconciling the button state', () async {
      final session = _FakePlaybackSession()
        ..stalePauseSnapshotOnPause = true;
      final provider = MusicProvider(media3ProviderSession: session);
      await provider.prepareMedia3ProviderSession();
      final song = _song('pause-state-refresh');
      await provider.playSong(song, queue: <Song>[song]);
      expect(provider.isPlaying, isTrue);

      await provider.pause();

      expect(session.calls, contains('refreshState'));
      expect(session.isPlaying, isFalse);
      expect(provider.isPlaying, isFalse);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('voice cues play and complete through the Media3 auxiliary backend', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      await provider.prepareMedia3ProviderSession();

      final playback = provider.playVoiceCue(
        Uri.parse('asset:///flutter_assets/assets/audio/resonate_voice/test.mp3'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(session.calls, contains(startsWith('voice:play:asset:///flutter_assets/')));

      session.states.add(_state(
        song: _song('voice-cue-test'),
        queueIndex: 0,
        voiceCuePlaying: true,
      ));
      await Future<void>.delayed(Duration.zero);
      session.states.add(_state(
        song: _song('voice-cue-test'),
        queueIndex: 0,
        voiceCuePlaying: false,
      ));

      await expectLater(playback, completes);
      provider.dispose();
      await session.states.close();
      await session.audioSessions.close();
    });

    test('requires an explicitly injected session without eagerly creating legacy players', () async {
      final provider = MusicProvider();
      expect(
        provider.debugLegacyEngineConstructed,
        isFalse,
        reason: 'Constructing a provider for policy/state work must not allocate two legacy players.',
      );
      await expectLater(
        provider.prepareMedia3ProviderSession(),
        throwsStateError,
      );
      expect(
        provider.debugLegacyEngineConstructed,
        isFalse,
        reason: 'A missing Media3 session must not silently construct the legacy engine.',
      );
      provider.dispose();
    });

    test('playback without an injected Media3 session fails closed without creating legacy engines', () async {
      final provider = MusicProvider();

      final played = await provider.playSong(_song('media3-session-required'));

      expect(played, isFalse);
      expect(provider.debugLegacyEngineConstructed, isFalse);
      expect(provider.isPlaying, isFalse);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    test('manual crossfade without an injected Media3 session fails closed without creating legacy engines', () async {
      final provider = MusicProvider();

      final crossed = await provider.performTrueCrossfade(
        milliseconds: 1200,
      );

      expect(crossed, isFalse);
      expect(provider.debugLegacyEngineConstructed, isFalse);
      expect(provider.isPlaying, isFalse);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    test('reattaches to a live native queue without reloading or seeking to stale position', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final current = _song('native-resume-current');
      final following = _song('native-resume-following');
      final session = _FakePlaybackSession()
        ..nativeMediaIdValue = current.id
        ..hasNativeQueueValue = true
        ..currentSongValue = current
        ..queueIndexValue = 0
        ..playingValue = true
        ..positionValue = const Duration(seconds: 73)
        ..durationValue = current.duration;
      final provider = MusicProvider(media3ProviderSession: session);

      await provider.enqueueSongs(<Song>[current, following]);
      await provider.prepareMedia3ProviderSession();

      expect(session.calls, contains('synchronizeQueue'));
      expect(session.calls, isNot(contains('loadQueue')));
      expect(session.calls, isNot(contains('seek:0')));
      expect(session.positionValue, const Duration(seconds: 73));
      expect(session.playingValue, isTrue);
      expect(provider.currentSong?.id, current.id);
      expect(provider.queueIndex, 0);
      expect(
        session.calls.indexOf('synchronizeQueue'),
        greaterThan(session.calls.indexOf('start')),
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.states.close();
      await session.audioSessions.close();
    });

    test('mirrors provider queue and settings before enabling the session handoff', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'Media3 startup must not construct the retired Flutter audio decks.');

      await provider.enqueueSongs(<Song>[_song('one'), _song('two')]);
      await provider.setRepeatMode(PlaybackRepeatMode.all);
      await provider.setShuffleEnabled(true);
      final expectedQueue = provider.queue.map((song) => song.id).toList();

      await provider.prepareMedia3ProviderSession();

      expect(provider.media3ProviderSessionPrepared, isTrue);
      expect(provider.media3ShadowState, isNull,
          reason: 'No Media3 snapshot has been published by the fake session.');
      // Queue mutation now activates the injected Media3 session before
      // explicit prepare; subsequent mode changes must be mirrored live.
      expect(session.calls, contains('loadQueue'));
      expect(session.calls, contains('repeat:all'));
      expect(session.calls, contains('shuffle:true'));
      expect(
        session.calls.indexOf('start'),
        lessThan(session.calls.indexOf('loadQueue')),
      );
      expect(
        session.calls.lastIndexOf('repeat:all'),
        greaterThan(session.calls.indexOf('loadQueue')),
      );
      expect(session.queue.map((song) => song.id).toList(), expectedQueue);
      expect(session.loadedIndex, provider.queueIndex);
      expect(session.repeatModeSet, PlaybackQueueRepeatMode.all);
      expect(session.shuffleModeSet, isTrue);
      expect(session.volumeSet, 1.0);
      expect(session.focusHandling, isFalse,
          reason: 'Preparing the transport session must not acquire audio focus.');
      expect(provider.media3ProviderSessionActive, isTrue);
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'A successful Media3 handoff must not create a legacy just_audio players.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(session.disposed, isTrue);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('audible recovery without Media3 fails closed without constructing legacy players', () async {
      final provider = MusicProvider();

      await provider.ensureAudiblePlayback();

      expect(provider.debugLegacyEngineConstructed, isFalse);
      expect(provider.isPlaying, isFalse);
      provider.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    test('fails closed when communication-state platform check throws', () async {
      const communicationChannel =
          MethodChannel('com.aetherion.resonate/media_store');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(communicationChannel, (call) async {
        throw PlatformException(
          code: 'COMMUNICATION_STATE_UNAVAILABLE',
          message: 'Simulated platform failure',
        );
      });

      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('communication-check-failure');

      try {
        expect(await provider.playSong(song, queue: <Song>[song]), isFalse);
        expect(session.calls, isNot(contains('play')),
            reason: 'Unknown communication state must never authorize playback.');
        expect(session.calls, isNot(contains('focus:true')),
            reason: 'Unknown communication state must never authorize focus acquisition.');
      } finally {
        provider.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(communicationChannel, null);
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('rechecks communication mode after Media3 session activation before claiming focus', () async {
      var simulateCall = false;
      var communicationChecks = 0;
      const communicationChannel =
          MethodChannel('com.aetherion.resonate/media_store');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(communicationChannel, (call) async {
        if (!simulateCall) return false;
        communicationChecks++;
        // The first check allows recovery; the second simulates a call starting
        // while the asynchronous Media3 activation/focus path is in progress.
        return communicationChecks >= 2;
      });

      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('focus-race');

      try {
        expect(await provider.playSong(song, queue: <Song>[song]), isTrue);
        expect(provider.media3ProviderSessionActive, isTrue);

        simulateCall = true;
        communicationChecks = 0;
        session.calls.clear();
        await provider.ensureAudiblePlayback();

        expect(communicationChecks, 2);
        expect(session.calls, isNot(contains('focus:true')),
            reason: 'A newly active call must prevent Media3 from reclaiming focus.');
        expect(session.calls, isNot(contains('play')),
            reason: 'Audible recovery must not restart playback during a call.');
      } finally {
        provider.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(communicationChannel, null);
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('audible recovery relinquishes Media3 focus if communication starts during focus request', () async {
      var simulateCall = false;
      var communicationChecks = 0;
      const communicationChannel =
          MethodChannel('com.aetherion.resonate/media_store');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(communicationChannel, (call) async {
        if (!simulateCall) return false;
        communicationChecks++;
        return communicationChecks >= 3;
      });

      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('audible-focus-request-race');

      try {
        expect(await provider.playSong(song, queue: <Song>[song]), isTrue);
        simulateCall = true;
        communicationChecks = 0;
        session.calls.clear();
        final focusGate = Completer<void>();
        session.focusEnableGate = focusGate;

        final recovery = provider.ensureAudiblePlayback();
        for (var attempt = 0;
            attempt < 40 && !session.calls.contains('focus:true');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(session.calls, contains('focus:true'));
        focusGate.complete();
        await recovery;

        expect(communicationChecks, 3);
        expect(session.calls, contains('focus:false'),
            reason: 'Media3 must relinquish focus when a call starts during the focus request.');
        expect(session.focusHandling, isFalse);
        expect(session.calls, isNot(contains('play')),
            reason: 'Audible recovery must not restart playback after focus is revoked.');
      } finally {
        provider.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(communicationChannel, null);
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('pause supersedes seek while Media3 activation is pending', () async {
      const communicationChannel =
          MethodChannel('com.aetherion.resonate/media_store');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(communicationChannel, (call) async => false);

      final session = _FakePlaybackSession();
      session.durationValue = const Duration(minutes: 3);
      final startGate = Completer<void>();
      session.startGate = startGate;
      final provider = MusicProvider(media3ProviderSession: session);

      try {
        final seek = provider.seek(const Duration(seconds: 5));
        for (var attempt = 0;
            attempt < 80 && !session.calls.contains('start');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(session.calls, contains('start'),
            reason: 'The test must hold Media3 activation before it completes.');

        final pause = provider.pause();
        startGate.complete();
        await Future.wait(<Future<void>>[seek, pause]);

        expect(session.calls, isNot(contains('seek:5000')),
            reason: 'A superseded seek must not run after pause takes ownership.');
        expect(session.calls, contains('pause'));
        expect(provider.debugLegacyEngineConstructed, isFalse,
            reason: 'A stale Media3 seek must never fall through to just_audio.');
      } finally {
        provider.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(communicationChannel, null);
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('pause supersedes resume while Media3 activation is pending', () async {
      const communicationChannel =
          MethodChannel('com.aetherion.resonate/media_store');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(communicationChannel, (call) async => false);

      final session = _FakePlaybackSession();
      final startGate = Completer<void>();
      session.startGate = startGate;
      final provider = MusicProvider(media3ProviderSession: session);

      try {
        final preparing = provider.prepareMedia3ProviderSession();
        for (var attempt = 0;
            attempt < 80 && !session.calls.contains('start');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(session.calls, contains('start'),
            reason: 'The test must hold Media3 activation before it completes.');

        final resume = provider.resumePlayback();
        final pause = provider.pause();
        startGate.complete();
        await Future.wait(<Future<void>>[preparing, resume, pause]);

        expect(session.calls, contains('pause'),
            reason: 'The later pause must be applied after activation completes.');
        expect(session.calls, isNot(contains('play')),
            reason: 'A superseded resume must not restart playback after pause.');
        expect(session.focusHandling, isFalse,
            reason: 'The completed pause must leave Media3 focus handling released.');
        expect(session.calls, contains('pause'));
        expect(session.focusHandling, isFalse);
        expect(provider.isPlaying, isFalse);
        expect(provider.debugLegacyEngineConstructed, isFalse,
            reason: 'A stale Media3 resume must never fall through to just_audio.');
      } finally {
        provider.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(communicationChannel, null);
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('resume relinquishes Media3 focus if communication starts during focus handoff', () async {
      var communicationChecks = 0;
      const communicationChannel =
          MethodChannel('com.aetherion.resonate/media_store');
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('resume-focus-race');

      try {
        // Establish the ordinary playback session before arming the race.
        // The focus request under test is the subsequent explicit resume.
        expect(await provider.playSong(song, queue: <Song>[song]), isTrue);
        await provider.pause();
        session.calls.clear();
        communicationChecks = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(communicationChannel, (call) async {
          communicationChecks++;
          // The first and post-activation checks pass. The call begins while
          // Media3 is enabling focus; the final check must release it.
          return communicationChecks >= 3;
        });

        await provider.resumePlayback();

        expect(communicationChecks, 3);
        expect(session.calls, contains('focus:true'));
        expect(session.calls, contains('focus:false'));
        expect(session.focusHandling, isFalse);
        expect(session.calls, isNot(contains('play')),
            reason: 'Resume must not start media playback after communication takes focus.');
        expect(provider.isPlaying, isFalse);
        expect(provider.debugLegacyEngineConstructed, isFalse);
      } finally {
        provider.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(communicationChannel, null);
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('clearing queue before explicit handoff activates and stops injected Media3', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);

      await provider.setQueue(<Song>[]);

      expect(provider.media3ProviderSessionActive, isTrue);
      expect(session.calls, contains('clearQueue'));
      expect(session.calls, contains('stop'));
      expect(provider.queue, isEmpty);
      expect(provider.debugLegacyEngineConstructed, isFalse);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('toggle before explicit handoff prepares and uses injected Media3 without creating legacy engines', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      expect(provider.debugLegacyEngineConstructed, isFalse);

      await provider.togglePlayPause();

      expect(provider.media3ProviderSessionActive, isTrue);
      expect(session.calls, contains('play'));
      expect(session.playingValue, isTrue);
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'An injected Media3 session must never fall through to lazy just_audio construction.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('queue edits, playback modes, navigation and repeated seeks stay on injected Media3', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('pre-handoff-first');
      final second = _song('pre-handoff-second');
      await provider.enqueueSongs(<Song>[first, second]);
      expect(provider.media3ProviderSessionActive, isTrue);
      expect(session.calls, contains('synchronizeQueue'));
      expect(provider.debugLegacyEngineConstructed, isFalse);

      await provider.setShuffleEnabled(true);
      expect(session.calls, contains('shuffle:true'));
      await provider.setRepeatMode(PlaybackRepeatMode.one);
      expect(session.calls, contains('repeat:one'));

      await provider.nextSong();
      expect(provider.media3ProviderSessionActive, isTrue);
      expect(session.calls, contains('next'));
      expect(provider.currentSong?.id, second.id);

      await provider.previousSong();
      expect(session.calls, contains('previous'));
      expect(provider.currentSong?.id, first.id);

      final cancelCountBeforeRepeatedSeeks =
          session.calls.where((call) => call == 'cancelCrossfade').length;
      await provider.seek(const Duration(seconds: 25));
      for (var index = 1; index <= 20; index++) {
        await provider.seek(Duration(seconds: 25 + index));
      }
      expect(session.calls, contains('seek:25000'));
      expect(session.calls, contains('seek:45000'));
      expect(
        session.calls.where((call) => call.startsWith('seek:')).length,
        21,
        reason: 'Every serialized seek target must be applied to the active Media3 deck.',
      );
      expect(session.positionValue, const Duration(seconds: 45));
      expect(
        session.calls.where((call) => call == 'cancelCrossfade').length,
        cancelCountBeforeRepeatedSeeks,
        reason: 'Manual seeks must not add idle native crossfade teardown calls.',
      );
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'Navigation and seeking must not construct the legacy legacy just_audio players.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('external MediaSession repeat changes reconcile into provider state', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('external-repeat');
      await provider.enqueueSongs(<Song>[song]);
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(song, queue: <Song>[song]), isTrue);
      expect(provider.repeatMode, PlaybackRepeatMode.off);

      // Simulates a repeat-mode update originating from Android's notification,
      // a headset transport control or Android Auto rather than Flutter UI.
      session.states.add(_state(
        song: song,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        repeatMode: 'one',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(provider.repeatMode, PlaybackRepeatMode.one);

      session.states.add(_state(
        song: song,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        repeatMode: 'all',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(provider.repeatMode, PlaybackRepeatMode.all);
      provider.dispose();
      await session.states.close();
      await session.audioSessions.close();
    });

    test('planned queue order overrides Shuffle temporarily without changing its saved preference', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      await provider.setShuffleEnabled(true);
      final first = _song('planned-first');
      final second = _song('planned-second');
      final third = _song('planned-third');
      final fourth = _song('planned-fourth');
      final fifth = _song('planned-fifth');

      expect(await provider.playSong(
        first,
        queue: <Song>[first, second, third],
        preserveQueueOrder: true,
      ), isTrue);
      expect(provider.queue.map((song) => song.id).toList(),
          [first.id, second.id, third.id]);
      expect(provider.queueOrderLocked, isTrue);
      expect(provider.shuffleEnabled, isFalse);
      expect(session.shuffleModeSet, isFalse);

      expect(await provider.enqueueSongs(
        <Song>[fourth, fifth],
        preserveOrder: true,
      ), isTrue);
      expect(provider.queue.map((song) => song.id).toList(),
          [first.id, second.id, third.id, fourth.id, fifth.id]);
      expect(session.shuffleModeSet, isFalse);

      // Selecting another item in the same planned queue must not unlock it.
      expect(await provider.playSong(
        second,
        queue: provider.queue,
        startIndex: 1,
      ), isTrue);
      expect(provider.queue.map((song) => song.id).toList(),
          [first.id, second.id, third.id, fourth.id, fifth.id]);
      expect(provider.queueOrderLocked, isTrue);
      expect(session.shuffleModeSet, isFalse);

      // A direct user Shuffle toggle overrides the temporary lock.
      await provider.setShuffleEnabled(true);
      expect(provider.queueOrderLocked, isFalse);
      expect(provider.shuffleEnabled, isTrue);
      expect(session.shuffleModeSet, isTrue);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('clearing upcoming queue awaits persistence and synchronizes Media3', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('clear-upcoming-current');
      final second = _song('clear-upcoming-next');
      final third = _song('clear-upcoming-later');

      expect(await provider.playSong(
        first,
        queue: <Song>[first, second, third],
      ), isTrue);
      session.calls.clear();

      await provider.clearUpcomingQueue();

      expect(session.queue.map((song) => song.id).toList(), [first.id]);
      expect(session.calls, contains('synchronizeQueue'));
      expect(provider.currentSong?.id, first.id);
      expect(provider.queueIndex, 0);
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'Clearing upcoming items must remain on the injected Media3 session.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('Media3 preload preserves the user playback speed when DJ tempo matching is inactive', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('preload-speed-outgoing');
      final second = _song('preload-speed-incoming');

      await provider.prepareMedia3ProviderSession();
      await provider.setPlaybackSpeedForFeatures(1.3);
      expect(session.playbackSpeedValue, 1.3);
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second],
      ), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.any((call) =>
                  call.startsWith('preloadNext:preload-speed-incoming:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(
        session.deckSpeeds,
        (1.3, 1.3),
        reason: 'A normal preload must not reset the active or standby deck to the DJ planner default rate.',
      );
      expect(provider.debugLegacyEngineConstructed, isFalse);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('removing the prepared incoming track invalidates a blocked Media3 preload', () async {
      final session = _FakePlaybackSession()
        ..preloadNextGate = Completer<void>();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('queue-edit-outgoing');
      final second = _song('queue-edit-prepared-incoming');
      final third = _song('queue-edit-new-incoming');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second, third],
      ), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.any((call) =>
                  call.startsWith('preloadNext:queue-edit-prepared-incoming:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        session.calls.any((call) =>
            call.startsWith('preloadNext:queue-edit-prepared-incoming:')),
        isTrue,
        reason: 'The first upcoming track should be prepared before the edit.',
      );

      expect(await provider.removeFromQueue(1), isTrue);
      expect(provider.upcomingQueue.map((song) => song.id).toList(),
          <String>[third.id]);
      expect(session.calls, contains('cancelCrossfade'));
      expect(session.calls, contains('cancelCrossfade'));

      session.preloadNextGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(session.calls.where((call) => call.startsWith('crossfade:')),
          isEmpty,
          reason: 'A stale preload must never commit after its target is removed.');
      expect(provider.currentSong?.id, first.id);
      expect(provider.queueIndex, 0);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('appending behind the prepared target preserves the Media3 preload', () async {
      final session = _FakePlaybackSession()
        ..preloadNextGate = Completer<void>();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('queue-append-outgoing');
      final second = _song('queue-append-prepared-target');
      final third = _song('queue-append-existing-tail');
      final fourth = _song('queue-append-new-tail');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second, third],
      ), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.any((call) =>
                  call.startsWith('preloadNext:queue-append-prepared-target:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        session.calls.any((call) =>
            call.startsWith('preloadNext:queue-append-prepared-target:')),
        isTrue,
      );

      session.calls.clear();
      expect(await provider.enqueueSongs(<Song>[fourth]), isTrue);
      expect(provider.upcomingQueue.map((song) => song.id).toList(),
          <String>[second.id, third.id, fourth.id]);
      expect(session.calls, contains('synchronizeQueue'));
      expect(
        session.calls,
        isNot(contains('cancelCrossfade')),
        reason: 'Appending after the prepared successor must not retire its standby deck.',
      );

      session.preloadNextGate!.complete();
      for (var attempt = 0;
          attempt < 100 && session.calls.where((call) => call.startsWith('deckSpeeds:')).isEmpty;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.preloadedSong?.id, second.id);
      expect(session.preloadedIndex, 1);
      expect(session.calls, isNot(contains('cancelCrossfade')));
      expect(provider.currentSong?.id, first.id);
      expect(provider.queueIndex, 0);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('rapid Next then Previous preempts a prepared Media3 DJ handoff', () async {
      final session = _FakePlaybackSession()
        ..preloadNextGate = Completer<void>();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('rapid-transport-outgoing');
      final second = _song('rapid-transport-prepared');
      final third = _song('rapid-transport-tail');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second, third],
      ), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.any((call) =>
                  call.startsWith('preloadNext:rapid-transport-prepared:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        session.calls.any((call) =>
            call.startsWith('preloadNext:rapid-transport-prepared:')),
        isTrue,
      );

      // Exercise two opposing transport commands while the incoming decoder
      // is still blocked. The second command must own the final queue position.
      await provider.nextSong();
      await provider.previousSong();
      expect(provider.currentSong?.id, first.id);
      expect(provider.queueIndex, 0);
      expect(session.calls, contains('cancelCrossfade'));

      session.preloadNextGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        session.calls.where((call) => call.startsWith('crossfade:')),
        isEmpty,
        reason: 'The pre-transport standby plan must not commit after Next/Previous.',
      );
      expect(provider.currentSong?.id, first.id);
      expect(provider.queueIndex, 0);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('restores the provider resume position into the new Media3 session before handoff', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      // Set the restored provider position before the first queue mutation:
      // queue synchronization activates the injected session immediately.
      provider.currentPosition = const Duration(seconds: 42);
      await provider.enqueueSongs(<Song>[_song('resume'), _song('next')]);

      await provider.prepareMedia3ProviderSession();

      expect(session.calls, contains('seek:42000'));
      expect(session.positionValue, const Duration(seconds: 42));
      expect(
        session.calls.indexOf('loadQueue'),
        lessThan(session.calls.indexOf('seek:42000')),
      );
      expect(session.calls, isNot(contains('focus:true')),
          reason: 'Restoring a queue position must not acquire audio focus.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('persists live Media3 position so force-stop recovery has a durable checkpoint', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('media3-resume-checkpoint');
      await provider.enqueueSongs(<Song>[song]);
      await provider.prepareMedia3ProviderSession();

      session.positionValue = const Duration(seconds: 42);
      session.playingValue = true;
      session.states.add(_state(
        song: song,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 42),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('playback_resume_position_ms'), 42000);
      expect(prefs.getString('playback_resume_song_id'), song.id);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('persists the queue index when Media3 promotes the next deck', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('queue-first');
      final second = _song('queue-second');
      await provider.enqueueSongs(<Song>[first, second]);
      await provider.prepareMedia3ProviderSession();

      session.currentSongValue = second;
      session.queueIndexValue = 1;
      session.positionValue = const Duration(seconds: 18);
      session.playingValue = true;
      session.states.add(_state(
        song: second,
        queueIndex: 1,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 18),
        activeDeckId: 'B',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(QueueStore.savedQueueIndexKey), 1);
      expect(prefs.getString('playback_resume_song_id'), second.id);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('reports native Engine A/B promotion and recovers DJ state on Media3 only', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('deck-identity');
      await provider.enqueueSongs(<Song>[song]);
      await provider.prepareMedia3ProviderSession();

      session.states.add(_state(
        song: song,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 12),
        activeDeckId: 'B',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.activeEngineLabel, 'B');
      expect(provider.isEngineA, isFalse);

      session.playingValue = true;
      provider.configureDjMode(beatAlignActive: true, tempoMatchActive: true, sfxActive: true);
      provider.configureDjMode(beatAlignActive: false, tempoMatchActive: false, sfxActive: false);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(session.calls, contains('deckSpeeds:1.0:1.0'));
      expect(session.calls, contains('gainFactors'));
      expect(session.gainFactors?['focusDuck'], 1.0,
          reason: 'DJ recovery must not leave a focus duck applied without focus loss');
      expect(session.focusHandling, isFalse,
          reason: 'DJ toggle must not acquire or transfer audio-focus ownership.');
      expect(session.playingValue, isTrue,
          reason: 'DJ toggle must not pause canonical Media3 playback');
      expect(session.calls, isNot(contains('pause')));
      expect(session.calls, isNot(contains('stop')));

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('routes play, pause, seek, next, previous and stop through the handed-off session', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      await provider.prepareMedia3ProviderSession();

      expect(await provider.playSong(
        _song('one'),
        queue: <Song>[_song('one'), _song('two')],
        startIndex: 0,
      ), isTrue);
      expect(session.calls, contains('play'));
      expect(provider.media3ProviderSessionActive, isTrue);
      expect(provider.debugLegacyEngineConstructed, isFalse);

      // The player control must read and command the canonical Media3 state;
      // it must not touch either lazy just_audio deck while the session owns
      // playback, including on repeated Play/Pause toggles.
      await provider.togglePlayPause();
      expect(session.calls, contains('pause'));
      expect(session.playingValue, isFalse);
      expect(provider.debugLegacyEngineConstructed, isFalse);
      await provider.togglePlayPause();
      expect(session.calls.where((call) => call == 'play').length, 2);
      expect(session.playingValue, isTrue);
      expect(provider.debugLegacyEngineConstructed, isFalse);

      await provider.pause();
      expect(session.calls, contains('pause'));
      await provider.seek(const Duration(seconds: 25));
      expect(session.positionValue, const Duration(seconds: 25));
      await provider.nextSong();
      expect(session.calls, contains('next'));
      expect(provider.currentSong?.id, 'two');
      await provider.previousSong();
      expect(session.calls, contains('previous'));
      expect(provider.currentSong?.id, 'one');
      await provider.stop();
      expect(session.calls, contains('stop'));

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('explicit queue selection cancels native crossfade before loading the selected track', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('queue-select-first');
      final second = _song('queue-select-second');
      final third = _song('queue-select-third');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second, third],
      ), isTrue);

      // Ignore cancellation performed by the initial Play Song command.
      session.calls.clear();
      expect(await provider.playQueueIndex(2), isTrue);

      final cancelIndex = session.calls.indexOf('cancelCrossfade');
      final overlayClearIndex = session.calls.indexOf('clearDeckEqOverlay:standby');
      final loadIndex = session.calls.lastIndexOf('loadQueue');
      expect(cancelIndex, greaterThanOrEqualTo(0),
          reason: 'Queue selection must invalidate a prepared native standby deck.');
      expect(overlayClearIndex, greaterThan(cancelIndex),
          reason: 'Transport cancellation must clear temporary standby bass ducking.');
      expect(loadIndex, greaterThan(overlayClearIndex),
          reason: 'The requested queue occurrence must load after transition cleanup.');
      expect(provider.currentSong?.id, third.id);
      expect(provider.queueIndex, 2);
      expect(session.currentSong?.id, third.id);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('external MediaSession transport keeps track, queue and controls synchronized', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('external-transport-first');
      final second = _song('external-transport-second');
      final third = _song('external-transport-third');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second, third],
      ), isTrue);

      // Resolve the initial optimistic selection first. Real Media3 publishes
      // the selected item after loadQueue; without this acknowledgement the
      // provider correctly treats the next different item as a delayed
      // outgoing snapshot while the initial selection is still pending.
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.currentSong?.id, first.id);
      expect(provider.queueIndex, 0);

      // Android notification, headset and Auto commands bypass Flutter
      // transport methods. Their canonical Media3 observations must still
      // update the provider's selected occurrence and transport controls.
      session.currentSongValue = second;
      session.queueIndexValue = 1;
      session.positionValue = const Duration(seconds: 11);
      session.playingValue = true;
      session.states.add(_state(
        song: second,
        queueIndex: 1,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 11),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.currentSong?.id, second.id);
      expect(provider.queueIndex, 1);
      expect(provider.currentPosition, const Duration(seconds: 11));
      expect(provider.isPlaying, isTrue);

      session.currentSongValue = third;
      session.queueIndexValue = 2;
      session.positionValue = const Duration(seconds: 3);
      session.playingValue = true;
      session.states.add(_state(
        song: third,
        queueIndex: 2,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 3),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.currentSong?.id, third.id);
      expect(provider.queueIndex, 2);
      expect(provider.currentPosition, const Duration(seconds: 3));
      expect(provider.isPlaying, isTrue);

      // A native pause/resume affects the session-level control even when
      // the queue occurrence itself does not change.
      session.playingValue = false;
      session.states.add(_state(
        song: third,
        queueIndex: 2,
        playing: false,
        playWhenReady: false,
        position: const Duration(seconds: 4),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.isPlaying, isFalse);
      expect(provider.currentSong?.id, third.id);

      session.playingValue = true;
      session.states.add(_state(
        song: third,
        queueIndex: 2,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 5),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(provider.isPlaying, isTrue);
      expect(provider.currentSong?.id, third.id);
      expect(provider.queueIndex, 2);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('fresh library selection is not reverted by a delayed native timeline snapshot', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('stale-ui-first');
      final second = _song('stale-ui-second');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second],
        startIndex: 0,
      ), isTrue);

      // Simulate Media3 accepting loadQueue while its readable timeline still
      // points at the outgoing item for a short interval.
      session.deferLoadQueueState = true;
      expect(await provider.playSong(
        second,
        queue: <Song>[first, second],
        startIndex: 1,
      ), isTrue);
      expect(provider.currentSong?.id, second.id);
      expect(provider.queueIndex, 1);
      expect(provider.currentPosition, Duration.zero);

      // A delayed callback for the outgoing track must not overwrite the
      // committed library selection while Media3 is publishing its timeline.
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 37),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(provider.currentSong?.id, second.id);
      expect(provider.queueIndex, 1);
      expect(provider.currentPosition, Duration.zero);

      // A pause edge from the still-visible outgoing timeline is global to the
      // MediaSession. It must update the Play/Pause control even while the
      // selected track identity remains fenced against that stale timeline.
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: false,
        playWhenReady: false,
        position: const Duration(seconds: 38),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(provider.isPlaying, isFalse);
      expect(provider.currentSong?.id, second.id);
      expect(provider.queueIndex, 1);
      expect(provider.currentPosition, Duration.zero);

      // Once the native timeline catches up, normal observation remains the
      // source of truth and must preserve the selected item.
      session.deferLoadQueueState = false;
      session.currentSongValue = second;
      session.queueIndexValue = 1;
      session.durationValue = second.duration;
      session.states.add(_state(
        song: second,
        queueIndex: 1,
        playing: true,
        playWhenReady: true,
        position: Duration.zero,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(provider.currentSong?.id, second.id);
      expect(provider.queueIndex, 1);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('preserves the selected occurrence when a queue contains duplicate song IDs', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final firstOccurrence = _song('duplicate-id');
      final secondOccurrence = Song(
        id: 'duplicate-id',
        title: 'Remastered',
        artist: 'Artist',
        album: 'Album',
        filePath: '/music/duplicate-id-remastered.mp3',
        duration: const Duration(minutes: 3),
        dateAdded: DateTime.utc(2026, 1, 1),
      );
      await provider.prepareMedia3ProviderSession();

      expect(await provider.playSong(
        secondOccurrence,
        queue: <Song>[firstOccurrence, secondOccurrence],
        startIndex: 1,
      ), isTrue);

      expect(session.loadedIndex, 1);
      expect(provider.queueIndex, 1);
      expect(provider.currentSong?.filePath,
          '/music/duplicate-id-remastered.mp3');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('uses canonical Media3 state for recovery without overriding an external pause', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('one');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(song, queue: <Song>[song]), isTrue);

      final playCallsBeforeRecovery =
          session.calls.where((call) => call == 'play').length;
      session.playingValue = false;
      session.states.add(_state(
        song: song,
        queueIndex: 0,
        position: const Duration(seconds: 42),
        playWhenReady: true,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(provider.currentPosition, const Duration(seconds: 42));
      expect(
        session.calls.where((call) => call == 'play').length,
        greaterThan(playCallsBeforeRecovery),
        reason: 'A stopped deck with native playWhenReady intent is recoverable.',
      );
      expect(session.playingValue, isTrue);
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'The Media3 watchdog must not construct legacy just_audio decks.');

      final playCallsAfterRecovery =
          session.calls.where((call) => call == 'play').length;
      session.playingValue = false;
      session.states.add(_state(
        song: song,
        queueIndex: 0,
        position: const Duration(seconds: 42),
        playWhenReady: false,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(
        session.calls.where((call) => call == 'play').length,
        playCallsAfterRecovery,
        reason: 'A native pause must not be undone by the recovery watchdog.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('advances completion through the canonical Media3 session', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('only-track');
      await provider.prepareMedia3ProviderSession();
      await provider.setRepeatMode(PlaybackRepeatMode.off);
      expect(await provider.playSong(song, queue: <Song>[song]), isTrue);

      session.playingValue = false;
      session.completedValue = true;
      session.positionValue = song.duration;
      session.states.add(_state(
        song: song,
        queueIndex: 0,
        completed: true,
        position: song.duration,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(session.calls, contains('stop'));
      expect(provider.isPlaying, isFalse);
      expect(provider.media3ProviderSessionActive, isTrue);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('restores persisted crossfade and arms Media3 without a UI toggle', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'crossfade_enabled': true,
        'crossfade_duration': 500.0,
        'crossfade_fade_type': 'ease_in_out',
      });
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('restored-fade-out');
      final second = _song('restored-fade-in');

      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      session.positionValue = const Duration(milliseconds: 177600);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(session.preloadedSong, isNull,
          reason: 'Crossfade preferences have not been hydrated yet.');

      final crossfade = CrossfadeProvider(music: provider);
      try {
        await crossfade.ready;
        expect(crossfade.isEnabled, isTrue);
        expect(crossfade.duration, 500.0);
        expect(provider.crossfadeEnabled, isTrue);
        expect(provider.crossfadeDurationMs, 500);
        expect(provider.crossfadeFadeType, 'ease_in_out');

        for (var attempt = 0;
            attempt < 40 && session.preloadedSong == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(session.preloadedSong?.id, second.id,
            reason: 'Restored settings must immediately arm the current track preload.');

        session.positionValue = const Duration(milliseconds: 178000);
        session.states.add(_state(
          song: first,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
        ));
        for (var attempt = 0;
            attempt < 60 && session.crossfadeDuration == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(session.crossfadeDuration, const Duration(milliseconds: 500));
        expect(provider.currentSong?.id, second.id);
      } finally {
        crossfade.dispose();
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('Repeat One crossfades the current track across decks when enabled', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final repeated = _song('repeat-one-dual-deck');
      final following = _song('repeat-one-following');

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(repeated, queue: <Song>[repeated, following]),
          isTrue,
        );
        await provider.setRepeatMode(PlaybackRepeatMode.one);
        await provider.setCrossfadeDuration(500);
        await provider.setCrossfadeEnabled(true);

        session.positionValue = const Duration(milliseconds: 170000);
        session.states.add(_state(
          song: repeated,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
          repeatMode: 'one',
        ));
        for (var attempt = 0;
            attempt < 100 && session.preloadedSong == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        expect(session.preloadedSong?.id, repeated.id);
        expect(session.preloadedIndex, 0,
            reason: 'Repeat One must preload the same queue occurrence, not advance.');
        expect(
          provider.debugLegacyEngineConstructed,
          isFalse,
          reason: 'Media3 must prepare the repeat deck without constructing just_audio engines.',
        );

        session.positionValue = const Duration(milliseconds: 178000);
        session.states.add(_state(
          song: repeated,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
          repeatMode: 'one',
        ));
        for (var attempt = 0;
            attempt < 100 && session.crossfadeDuration == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        expect(session.crossfadeDuration, const Duration(milliseconds: 500));
        expect(session.currentSongValue?.id, repeated.id);
        expect(session.queueIndexValue, 0);
        expect(session.activeDeckIdValue, 'B',
            reason: 'The second copy should become the active physical deck.');
        expect(session.repeatModeSet, PlaybackQueueRepeatMode.one);
        expect(provider.currentSong?.id, repeated.id);
        expect(provider.queueIndex, 0);
        expect(
          provider.debugLegacyEngineConstructed,
          isFalse,
          reason: 'Native dual-deck Repeat One must remain entirely on Media3.',
        );
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('Repeat One stays on one deck when crossfade is disabled', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final repeated = _song('repeat-one-single-deck');
      final following = _song('repeat-one-single-deck-following');

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(repeated, queue: <Song>[repeated, following]),
          isTrue,
        );
        await provider.setRepeatMode(PlaybackRepeatMode.one);
        expect(session.repeatModeSet, PlaybackQueueRepeatMode.one);

        session.positionValue = const Duration(milliseconds: 170000);
        session.states.add(_state(
          song: repeated,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
          repeatMode: 'one',
        ));
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(session.preloadedSong, isNull);
        expect(session.crossfadeDuration, isNull);
        expect(session.calls.where((call) => call.startsWith('preloadNext:')), isEmpty);
        expect(provider.currentSong?.id, repeated.id);
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('shortens a late crossfade to preserve the outgoing deck tail guard', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('late-shortened-fade-out');
      final second = _song('late-shortened-fade-in');
      try {
        await provider.prepareMedia3ProviderSession();
        expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
        await provider.setCrossfadeDuration(12000);

        session.positionValue = const Duration(milliseconds: 165000);
        session.states.add(_state(
          song: first,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
        ));
        for (var attempt = 0;
            attempt < 100 && session.preloadedSong == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(session.preloadedSong?.id, second.id);

        // Five seconds remain, shorter than the configured 12-second blend.
        session.positionValue = const Duration(milliseconds: 175000);
        session.states.add(_state(
          song: first,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
        ));
        for (var attempt = 0;
            attempt < 100 && session.crossfadeDuration == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        expect(session.crossfadeDuration, const Duration(milliseconds: 4850),
            reason: 'The fade must end 150ms before the outgoing item ends.');
        expect(provider.currentSong?.id, second.id);
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('starts the exact minimum safe fade window but defers one millisecond below it', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('minimum-window-fade-out');
      final second = _song('minimum-window-fade-in');
      try {
        await provider.prepareMedia3ProviderSession();
        expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
        await provider.setCrossfadeDuration(12000);

        session.positionValue = const Duration(milliseconds: 165000);
        session.states.add(_state(
          song: first,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
        ));
        for (var attempt = 0;
            attempt < 100 && session.preloadedSong == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(session.preloadedSong?.id, second.id);

        // Exactly 1,200ms is accepted; the 150ms tail guard leaves 1,050ms.
        session.positionValue = const Duration(milliseconds: 178800);
        session.states.add(_state(
          song: first,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
        ));
        for (var attempt = 0;
            attempt < 100 && session.crossfadeDuration == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(session.crossfadeDuration, const Duration(milliseconds: 1050));

        // A separate session verifies the strict lower boundary (1,199ms).
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }

      final unsafeSession = _FakePlaybackSession();
      final unsafeProvider = MusicProvider(media3ProviderSession: unsafeSession);
      final unsafeOutgoing = _song('unsafe-tail-out');
      final unsafeIncoming = _song('unsafe-tail-in');
      try {
        await unsafeProvider.prepareMedia3ProviderSession();
        expect(
          await unsafeProvider.playSong(
            unsafeOutgoing,
            queue: <Song>[unsafeOutgoing, unsafeIncoming],
          ),
          isTrue,
        );
        await unsafeProvider.setCrossfadeDuration(12000);
        unsafeSession.positionValue = const Duration(milliseconds: 165000);
        unsafeSession.states.add(_state(
          song: unsafeOutgoing,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: unsafeSession.positionValue,
        ));
        for (var attempt = 0;
            attempt < 100 && unsafeSession.preloadedSong == null;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(unsafeSession.preloadedSong?.id, unsafeIncoming.id);

        unsafeSession.positionValue = const Duration(milliseconds: 178801);
        unsafeSession.states.add(_state(
          song: unsafeOutgoing,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: unsafeSession.positionValue,
        ));
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(unsafeSession.crossfadeDuration, isNull);
        expect(unsafeSession.currentSongValue?.id, unsafeOutgoing.id);
        expect(unsafeSession.calls.where((call) => call.startsWith('crossfade:')), isEmpty);
      } finally {
        unsafeProvider.dispose();
        await Future<void>.delayed(Duration.zero);
        await unsafeSession.audioSessions.close();
        await unsafeSession.states.close();
      }
    });

    test('defers crossfade without replacing the active queue while standby preload is slow', () async {
      final session = _FakePlaybackSession()
        ..preloadNextGate = Completer<void>();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('slow-preload-out');
      final second = _song('slow-preload-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 && !session.calls.any((call) => call.startsWith('preloadNext:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls.any((call) => call.startsWith('preloadNext:')), isTrue);

      // Reach the normal trigger window while the native standby preparation
      // is still deliberately blocked. The outgoing queue must remain intact.
      session.positionValue = const Duration(milliseconds: 178000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 2200));

      expect(session.calls.where((call) => call == 'loadQueue').length, 1,
          reason: 'A slow standby preload must not trigger a hard queue replacement.');
      expect(session.calls.where((call) => call == 'play').length, 1,
          reason: 'The active deck must not be restarted while preload is pending.');
      expect(session.calls.where((call) => call.startsWith('crossfade:')), isEmpty);

      session.preloadNextGate!.complete();
      for (var attempt = 0;
          attempt < 100 && !session.calls.any((call) => call.startsWith('deckSpeeds:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 && session.currentSongValue?.id != second.id;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.currentSongValue?.id, second.id,
          reason: 'Once standby preparation completes, the safe crossfade should resume normally.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('partial DJ preload speed failure independently restores both deck rates', () async {
      final session = _FakePlaybackSession()..throwOnDeckSpeedOnce = true;
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('partial-speed-preload-out');
      final second = _song('partial-speed-preload-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.contains('deckSpeeds:1.0:1.0');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(session.calls, contains('deckSpeeds:partial_failure'));
      expect(session.calls, contains('clearDeckEqOverlay:standby'));
      expect(session.calls, contains('deckSpeeds:1.0:1.0'),
          reason: 'A partially applied tempo match must be reset after preload failure.');
      expect(session.deckSpeeds, (1.0, 1.0));
      expect(provider.currentSong?.id, first.id);
      expect(session.calls.where((call) => call.startsWith('crossfade:')), isEmpty);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('late standby completion defers to the native queue instead of reloading playback', () async {
      final session = _FakePlaybackSession()
        ..preloadNextGate = Completer<void>();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('late-preload-out');
      final second = _song('late-preload-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 && !session.calls.any((call) => call.startsWith('preloadNext:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls.any((call) => call.startsWith('preloadNext:')), isTrue);

      // Trigger the transition with two seconds remaining. The decoder finishes
      // just before the two-second wait expires, leaving too little room for a
      // validated fade. That must not take the hard queue-reload fallback.
      session.positionValue = const Duration(milliseconds: 178000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 1700));
      session.positionValue = const Duration(milliseconds: 179000);
      session.preloadNextGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 600));

      expect(session.calls.where((call) => call == 'loadQueue').length, 1,
          reason: 'A late standby deck must not reload the active queue.');
      expect(session.calls.where((call) => call == 'play').length, 1,
          reason: 'Natural queue completion must retain ownership of playback.');
      expect(session.calls.where((call) => call.startsWith('crossfade:')), isEmpty);
      expect(session.calls, contains('cancelCrossfade'));
      expect(session.calls, contains('deckSpeeds:1.0:1.0'));
      expect(provider.currentSong?.id, first.id);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('manual transport invalidates a blocked preload without poisoning the next preload', () async {
      final session = _FakePlaybackSession()
        ..preloadNextGate = Completer<void>();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('cancel-preload-out');
      final second = _song('cancel-preload-in');
      final third = _song('cancel-preload-next');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.any((call) => call.startsWith('preloadNext:cancel-preload-in:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        session.calls.any((call) => call.startsWith('preloadNext:cancel-preload-in:')),
        isTrue,
      );

      // A new explicit selection owns transport while the old standby load is
      // still blocked. Its late completion must not keep the preload lock set.
      expect(await provider.playSong(second, queue: <Song>[second, third]), isTrue);
      final cancelCountAfterSelection =
          session.calls.where((call) => call == 'cancelCrossfade').length;
      session.preloadNextGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(
        session.calls.where((call) => call == 'cancelCrossfade').length,
        cancelCountAfterSelection,
        reason: 'A stale preload continuation must not cancel a newer standby operation.',
      );

      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: second,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.any((call) => call.startsWith('preloadNext:cancel-preload-next:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        session.calls.any((call) => call.startsWith('preloadNext:cancel-preload-next:')),
        isTrue,
        reason: 'A stale preload completion must not leave the next queue occurrence permanently un-preloadable.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('manual pause still resets DJ deck speeds when standby EQ cleanup fails', () async {
      final session = _FakePlaybackSession()
        ..throwOnClearDeckEqOverlay = true
        ..deckSpeeds = (1.04, 0.96);
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('pause-cleanup-out');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first]), isTrue);
      session.calls.clear();

      await provider.pause();
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('deckSpeeds:1.0:1.0');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(session.calls, contains('cancelCrossfade'));
      expect(session.calls, contains('clearDeckEqOverlay:standby'));
      expect(
        session.calls,
        contains('deckSpeeds:1.0:1.0'),
        reason: 'EQ cleanup failure must not strand tempo-matched rates after manual pause.',
      );
      expect(session.deckSpeeds, (1.0, 1.0));

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('failed standby preload preserves the active queue for gapless completion', () async {
      final session = _FakePlaybackSession()..throwOnPreloadNext = true;
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('preload-failure-out');
      final second = _song('preload-failure-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      await provider.setCrossfadeDuration(500);

      // Trigger the lead-in preload window, then wait for its failure to settle.
      session.positionValue = const Duration(milliseconds: 170000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 && !session.calls.any((call) => call.startsWith('preloadNext:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls.any((call) => call.startsWith('preloadNext:')), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      // Enter the normal fade trigger window after standby decoding has failed.
      session.positionValue = const Duration(milliseconds: 178000);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 180));

      expect(session.calls.where((call) => call == 'loadQueue').length, 1,
          reason: 'A failed standby decode must not replace the playing queue.');
      expect(session.calls.where((call) => call == 'play').length, 1,
          reason: 'A failed standby decode must not restart playback.');
      expect(session.calls, contains('cancelCrossfade'));
      expect(session.calls, contains('deckSpeeds:1.0:1.0'));
      expect(session.currentSongValue?.id, first.id);
      expect(session.playingValue, isTrue);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('native standby error preserves outgoing playback, selected speed and queue completion ownership', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'crossfade_enabled': true,
        'crossfade_duration': 500.0,
      });
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('standby-error-out');
      final second = _song('standby-error-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      // Hydrate the persisted opt-in through the same provider lifecycle used
      // by the app; SharedPreferences alone does not enable crossfade in
      // MusicProvider.
      final crossfade = CrossfadeProvider(music: provider);
      await crossfade.ready;
      expect(provider.crossfadeEnabled, isTrue);
      await provider.setPlaybackSpeedForFeatures(1.15);
      // Ignore the setup-time deck reset; this counter must observe the failed
      // transition's own cancellation and speed restoration.
      session.cancelledTransitionSpeedResetCount = 0;
      // Preload belongs to the lead-in window, not the fade-arm window.
      // At 2.4s remaining the ordinary 500ms crossfade is already too late
      // to request a fresh preload, so first place playback 10s from the end.
      session.positionValue = const Duration(milliseconds: 170000);
      expect(provider.canCrossfadeNext, isTrue);
      expect(session.isPlaying, isTrue);
      provider.onCrossfadeSettingsRestored();
      for (var attempt = 0;
          attempt < 100 && session.preloadedSong?.id != second.id;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.preloadedSong?.id, second.id,
          reason: 'The selected standby occurrence must be prepared in the preload lead-in window.');

      // Now enter the native fade trigger window and report the simulated
      // standby decode error from the crossfade command itself.
      session.positionValue = const Duration(milliseconds: 178000);
      session.emitIncomingErrorOnCrossfade = true;
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('crossfade:incoming_error');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls, contains('crossfade:incoming_error'));
      for (var attempt = 0;
          attempt < 100 && session.cancelledTransitionSpeedResetCount == 0;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.cancelledTransitionSpeedResetCount, 1);
      expect(session.deckSpeeds, (1.15, 1.15),
          reason: 'Both native decks must return to the user-selected playback rate.');
      expect(session.calls.where((call) => call == 'loadQueue').length, 1,
          reason: 'A failed native fade must not reload the incoming queue item.');
      expect(session.calls.where((call) => call == 'play').length, 1,
          reason: 'Recovery must not restart either deck.');
      expect(session.currentSongValue?.id, first.id);
      expect(session.queueIndexValue, 0);
      expect(session.positionValue, const Duration(milliseconds: 178000));
      expect(session.playingValue, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      session.positionValue = const Duration(milliseconds: 178500);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
        crossfadeStatus: 'cancelled',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        session.calls.where((call) => call == 'crossfade:incoming_error').length,
        1,
        reason: 'The failed occurrence pair must remain deferred until canonical queue completion.',
      );
      crossfade.dispose();
      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('does not consult retired just_audio duration when Media3 duration is unavailable', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('duration-unavailable-out');
      final second = _song('duration-unavailable-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      await provider.setCrossfadeDuration(500);

      session.durationValue = null;
      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(session.preloadedSong, isNull);
      expect(session.crossfadeDuration, isNull);
      expect(provider.debugLegacyEngineConstructed, isFalse,
          reason: 'Media3 duration unavailability must not fall back to a retired legacy player.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('runs automatic crossfade and DJ deck commands through the Media3 session', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('fade-out');
      final second = _song('fade-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second],
      ), isTrue);
      await provider.setCrossfadeDuration(500);
      session.playbackSpeedValue = 1.15;

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 180));

      expect(session.preloadedSong?.id, 'fade-in');
      expect(session.preloadedIndex, 1);
      expect(session.crossfadeDuration, isNotNull);
      expect(session.calls, contains('crossfade:500'));
      expect(session.calls, contains('deckSpeeds:1.15:1.15'));
      expect(session.deckSpeeds, (1.15, 1.15));
      expect(provider.currentSong?.id, 'fade-in');
      expect(provider.media3ProviderSessionActive, isTrue);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('automatic crossfade promotes the exact next queue occurrence when media IDs repeat', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('duplicate-occurrence-out');
      final repeated = _song('duplicate-occurrence-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        outgoing,
        queue: <Song>[outgoing, repeated, repeated],
      ), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: outgoing,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));

      for (var attempt = 0;
          attempt < 120 && provider.queueIndex != 1;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(session.preloadedSong?.id, repeated.id);
      expect(session.preloadedIndex, 1);
      expect(provider.currentSong?.id, repeated.id);
      expect(provider.queueIndex, 1);
      expect(
        session.calls.where((call) => call.startsWith('crossfade:')).length,
        1,
        reason: 'The first repeated media occurrence must be promoted once, not confused with the later entry.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('crossfade timing shares executor duration and converts wall time at playback speed', () {
      expect(
        CrossfadeOrchestrator.executionDurationMs(
          configuredDurationMs: 4000,
          djActive: true,
          djBiasMs: -1000,
        ),
        3000,
      );
      expect(
        CrossfadeOrchestrator.executionDurationMs(
          configuredDurationMs: 4000,
          djActive: true,
          djBiasMs: 5000,
        ),
        6500,
      );
      expect(
        CrossfadeOrchestrator.executionDurationMs(
          configuredDurationMs: 20000,
          djActive: false,
        ),
        12000,
      );

      final slow = CrossfadeOrchestrator.timing(
        configuredDurationMs: 4000,
        djActive: true,
        djBiasMs: -1000,
        playbackSpeed: 0.5,
      );
      final fast = CrossfadeOrchestrator.timing(
        configuredDurationMs: 4000,
        djActive: true,
        djBiasMs: -1000,
        playbackSpeed: 2.0,
      );
      expect(slow.effectiveFadeMs, 3000);
      expect(fast.effectiveFadeMs, 3000);
      expect(fast.triggerWindowMs, slow.triggerWindowMs * 4);
      expect(fast.fadeArmWindowMs, slow.fadeArmWindowMs * 4);
    });

    test('native promotion tolerates incoming identity arriving before active deck snapshot', () async {
      final session = _FakePlaybackSession()
        ..delayActiveDeckPromotion = true;
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('promotion-order-outgoing');
      final incoming = _song('promotion-order-incoming');
      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(outgoing, queue: <Song>[outgoing, incoming]),
          isTrue,
        );
        await provider.setCrossfadeDuration(500);
        session.positionValue = const Duration(seconds: 178);
        session.states.add(_state(
          song: outgoing,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
        ));

        for (var attempt = 0;
            attempt < 150 && provider.queueIndex != 1;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));

        expect(session.crossfadeStatusValue, 'completed');
        expect(session.activeDeckIdValue, 'B');
        expect(provider.currentSong?.id, incoming.id);
        expect(provider.queueIndex, 1);
        expect(
          session.calls.where((call) => call == 'loadQueue').length,
          1,
          reason: 'The publication gap must not trigger stale-target recovery or reload the promoted track.',
        );
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('post-promotion recovery preserves incoming position without reloading or replaying', () async {
      final session = _FakePlaybackSession()
        ..throwOnPromotedDeckSpeedResetOnce = true;
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('post-promotion-recovery-out');
      final incoming = _song('post-promotion-recovery-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        outgoing,
        queue: <Song>[outgoing, incoming],
      ), isTrue);
      await provider.setCrossfadeDuration(500);
      final gainFactorCallsBeforeFade =
          session.calls.where((call) => call == 'gainFactors').length;

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: outgoing,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));

      for (var attempt = 0;
          attempt < 120 &&
              !session.calls.contains('deckSpeeds:promoted_reset_failure');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      for (var attempt = 0;
          attempt < 120 &&
              session.calls.where((call) => call == 'gainFactors').length <
                  gainFactorCallsBeforeFade + 2;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(session.currentSongValue?.id, incoming.id);
      expect(session.queueIndexValue, 1);
      expect(session.positionValue, const Duration(seconds: 17));
      expect(
        session.calls.where((call) => call == 'loadQueue').length,
        1,
        reason: 'An already-promoted track must never be loaded again at position zero.',
      );
      expect(
        session.calls.where((call) => call == 'play').length,
        1,
        reason: 'Post-promotion recovery must not issue another Play.',
      );
      expect(session.calls, contains('deckSpeeds:1.0:1.0'));
      expect(session.calls, contains('volume:1.0'));

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('library selection after crossfade promotion resists delayed outgoing state', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(
        media3ProviderSession: session,
      );
      final first = _song('promotion-outgoing');
      final second = _song('promotion-promoted');
      final third = _song('promotion-library-selection');
      final queue = <Song>[first, second, third];
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: queue), isTrue);

      // Confirm the initial native selection before exercising a real
      // crossfade promotion from deck A to deck B.
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await provider.setCrossfadeDuration(500);
      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 180));

      expect(session.activeDeckIdValue, 'B');
      expect(provider.currentSong?.id, second.id);
      expect(provider.queueIndex, 1);
      expect(provider.isPlaying, isTrue);

      // Immediately selecting a library track after promotion must win over
      // delayed snapshots still describing the promoted/outgoing timeline.
      session.deferLoadQueueState = true;
      expect(await provider.playSong(
        third,
        queue: queue,
        startIndex: 2,
      ), isTrue);
      expect(provider.currentSong?.id, third.id);
      expect(provider.queueIndex, 2);
      expect(provider.currentPosition, Duration.zero);

      session.states.add(_state(
        song: second,
        queueIndex: 1,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 24),
        activeDeckId: 'B',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(provider.currentSong?.id, third.id);
      expect(provider.queueIndex, 2);
      expect(provider.currentPosition, Duration.zero);
      expect(provider.isPlaying, isTrue);

      // The session-level pause edge must still update immediately while the
      // stale timeline is fenced from changing the selected library track.
      session.states.add(_state(
        song: second,
        queueIndex: 1,
        playing: false,
        playWhenReady: false,
        position: const Duration(seconds: 25),
        activeDeckId: 'B',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(provider.isPlaying, isFalse);
      expect(provider.currentSong?.id, third.id);
      expect(provider.queueIndex, 2);
      expect(provider.currentPosition, Duration.zero);
      expect(provider.isPlaying, isFalse);

      // The opposite transport edge must also publish without waiting for the
      // selected timeline to catch up.
      session.states.add(_state(
        song: second,
        queueIndex: 1,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 26),
        activeDeckId: 'B',
      ));
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(provider.isPlaying, isTrue);
      expect(provider.currentSong?.id, third.id);
      expect(provider.currentPosition, Duration.zero);
      expect(provider.isPlaying, isTrue);

      // Once the selected item is published by Media3, its own state becomes
      // canonical again, including position and resumed transport state.
      session.deferLoadQueueState = false;
      session.currentSongValue = third;
      session.queueIndexValue = 2;
      session.durationValue = third.duration;
      session.positionValue = const Duration(seconds: 2);
      session.states.add(_state(
        song: third,
        queueIndex: 2,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(provider.currentSong?.id, third.id);
      expect(provider.queueIndex, 2);
      expect(provider.currentPosition, const Duration(seconds: 2));
      expect(provider.isPlaying, isTrue);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('overlay cleanup failure does not skip DJ deck speed reset', () async {
      final session = _FakePlaybackSession()
        ..throwOnCrossfade = true
        ..throwOnClearDeckEqOverlay = true;
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('cleanup-failure-out');
      final second = _song('cleanup-failure-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('crossfade:failed');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls, contains('crossfade:failed'));
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('deckSpeeds:1.0:1.0');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(session.calls, contains('clearDeckEqOverlay:standby'));
      expect(
        session.calls,
        contains('deckSpeeds:1.0:1.0'),
        reason: 'A failed overlay clear must not strand a tempo-matched deck rate.',
      );
      expect(
        session.calls.where((call) => call == 'loadQueue').length,
        1,
        reason: 'Cleanup failure must not turn the failed fade into a queue reload.',
      );
      expect(
        session.calls.where((call) => call == 'play').length,
        1,
        reason: 'Cleanup failure must not restart playback.',
      );
      expect(
        provider.debugLegacyEngineConstructed,
        isFalse,
        reason: 'A failed native crossfade must recover through Media3, never the legacy just_audio pair.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('manual pause cancels an active native fade without promoting or restarting', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('pause-active-fade-out');
      final incoming = _song('pause-active-fade-in');
      await provider.prepareMedia3ProviderSession();
      expect(
        await provider.playSong(outgoing, queue: <Song>[outgoing, incoming]),
        isTrue,
      );
      await provider.setPlaybackSpeedForFeatures(1.15);
      await provider.setCrossfadeDuration(500);
      session.crossfadeGate = Completer<void>();

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: outgoing,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 && !session.calls.any((call) => call.startsWith('crossfade:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls, contains('crossfade:500'));
      expect(session.currentSongValue?.id, outgoing.id);

      final playCallsBeforePause =
          session.calls.where((call) => call == 'play').length;
      final pause = provider.pause();
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('cancelCrossfade');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(session.calls, contains('cancelCrossfade'));
      session.crossfadeGate!.complete();
      await pause;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(session.currentSongValue?.id, outgoing.id);
      expect(session.playingValue, isFalse);
      expect(session.crossfadeStatus, 'cancelled');
      expect(session.calls, contains('clearDeckEqOverlay:standby'));
      expect(session.calls, contains('deckSpeeds:1.15:1.15'),
          reason: 'Cancelling a fade must preserve the user-selected playback rate.');
      expect(
        session.calls.where((call) => call == 'play').length,
        playCallsBeforePause,
        reason: 'The cancelled fade continuation must not restart playback.',
      );
      expect(
        session.calls.where((call) => call == 'loadQueue').length,
        1,
        reason: 'Cancellation must not trigger a stale queue-reload fallback.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('pause during post-promotion deck reset prevents stale transition finalization', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'audio_focus_pause_resume_fade_enabled': false,
      });
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('pause-promotion-reset-out');
      final incoming = _song('pause-promotion-reset-in');
      await provider.prepareMedia3ProviderSession();
      expect(
        await provider.playSong(outgoing, queue: <Song>[outgoing, incoming]),
        isTrue,
      );
      await provider.setCrossfadeDuration(500);
      final resetGate = Completer<void>();
      session.deckSpeedResetGate = resetGate;

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: outgoing,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 120 &&
              !session.calls.contains('deckSpeeds:reset_waiting');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls, contains('crossfade:500'));
      expect(session.currentSongValue?.id, incoming.id);
      expect(session.calls, contains('deckSpeeds:reset_waiting'));

      final volumeWritesBeforePause = session.calls
          .where((call) => call.startsWith('volume:'))
          .length;
      final pause = provider.pause();
      await pause;
      expect(session.playingValue, isFalse);
      // Let the older transition's native reset complete only after Pause
      // has invalidated its generation and completed its own cleanup.
      resetGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(provider.isPlaying, isFalse);
      expect(session.playingValue, isFalse);
      expect(
        session.calls.where((call) => call.startsWith('volume:')).length,
        volumeWritesBeforePause,
        reason: 'A stale post-promotion continuation must not rewrite master gain after Pause.',
      );
      expect(
        session.calls.where((call) => call == 'play').length,
        1,
        reason: 'Promotion cleanup must not issue a new Play after Pause.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('pause during crossfade fallback cannot be followed by a stale play', () async {
      final session = _FakePlaybackSession()
        ..throwOnCrossfade = true;
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('pause-fade-out');
      final second = _song('pause-fade-in');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(first, queue: <Song>[first, second]), isTrue);
      await provider.setCrossfadeDuration(500);
      // Ignore the expected cancel issued by the initial play command; only
      // hold the cleanup belonging to the deliberately failed crossfade.
      session.cancelCrossfadeGate = Completer<void>();

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));

      for (var attempt = 0;
          attempt < 60 && !session.calls.contains('crossfade:failed');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls, contains('crossfade:failed'));
      expect(session.calls, contains('cancelCrossfade'));

      final playCallsBeforePause =
          session.calls.where((call) => call == 'play').length;
      final pause = provider.pause();
      session.cancelCrossfadeGate!.complete();
      await pause;
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(session.playingValue, isFalse);
      expect(
        session.calls.where((call) => call == 'play').length,
        playCallsBeforePause,
        reason: 'A failed crossfade fallback must not restart after Pause.',
      );
      expect(
        provider.debugLegacyEngineConstructed,
        isFalse,
        reason: 'A failed native crossfade must not fall back to just_audio, even when Pause preempts recovery.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('Media3 completion watchdog recovers a transition that never settles', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('completion-stalled-fade-out');
      final incoming = _song('completion-stalled-fade-in');
      final following = _song('completion-stalled-fade-following');
      final fadeGate = Completer<void>();
      session.crossfadeGate = fadeGate;

      await provider.prepareMedia3ProviderSession();
      expect(
        await provider.playSong(
          outgoing,
          queue: <Song>[outgoing, incoming, following],
        ),
        isTrue,
      );
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: outgoing,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.any((call) => call.startsWith('crossfade:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls, contains('crossfade:500'));

      // Completion is a one-shot native event. Keep the transition Future
      // unresolved to reproduce the state where its normal finally/drain path
      // can never run.
      session.completedValue = true;
      session.playingValue = false;
      session.positionValue = outgoing.duration;
      session.states.add(_state(
        song: outgoing,
        queueIndex: 0,
        completed: true,
        playing: false,
        playWhenReady: true,
        position: outgoing.duration,
        crossfadeStatus: 'fading',
      ));

      // Crossfade-enabled watchdog grace is five seconds at this duration.
      await Future<void>.delayed(const Duration(milliseconds: 5350));
      expect(
        session.calls,
        contains('cancelCrossfade'),
        reason: 'The completion watchdog must revoke and cancel a stuck fade.',
      );

      // Let the cancelled native operation return after recovery has taken
      // ownership; its stale continuation must not promote or reload a track.
      if (!fadeGate.isCompleted) fadeGate.complete();
      for (var attempt = 0;
          attempt < 160 && provider.currentSong?.id != incoming.id;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(provider.currentSong?.id, incoming.id);
      expect(provider.queueIndex, 1);
      expect(session.currentSongValue?.id, incoming.id);
      expect(session.playingValue, isTrue);
      expect(
        session.calls.where((call) => call == 'loadQueue').length,
        2,
        reason: 'A stalled transition must result in exactly one queue advance.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('completion advance defers rather than skipping the queue when communication begins', () async {
      const communicationChannel =
          MethodChannel('com.aetherion.resonate/media_store');
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('completion-communication-outgoing');
      final incoming = _song('completion-communication-incoming');

      await provider.prepareMedia3ProviderSession();
      expect(
        await provider.playSong(
          outgoing,
          queue: <Song>[outgoing, incoming],
        ),
        isTrue,
      );

      // Ignore the focus claim used to start the outgoing track. The
      // assertions below cover only work performed after the call begins.
      session.calls.clear();

      // Model a call/VoIP session beginning just as the current track ends.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(communicationChannel, (call) async {
        if (call.method == 'isCommunicationActive') return true;
        return null;
      });
      session.completedValue = true;
      session.playingValue = false;
      session.positionValue = outgoing.duration;

      await provider.onTrackEnded(outgoing.id);

      expect(provider.currentSong?.id, outgoing.id);
      expect(provider.queueIndex, 0);
      expect(session.currentSongValue?.id, outgoing.id);
      expect(
        session.calls,
        isNot(contains('loadQueue')),
        reason: 'A communication interruption must not replace the active queue.',
      );
      expect(session.calls, isNot(contains('focus:true')));

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('completion during a cancelled Media3 fade advances the queue once', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('completion-cancelled-fade-out');
      final incoming = _song('completion-cancelled-fade-in');
      final following = _song('completion-cancelled-fade-following');
      final fadeGate = Completer<void>();
      session.crossfadeGate = fadeGate;

      await provider.prepareMedia3ProviderSession();
      expect(
        await provider.playSong(
          outgoing,
          queue: <Song>[outgoing, incoming, following],
        ),
        isTrue,
      );
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: outgoing,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 100 &&
              !session.calls.any((call) => call.startsWith('crossfade:'));
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.calls, contains('crossfade:500'));
      expect(session.currentSongValue?.id, outgoing.id);

      // Native completion arrives while the transition owns queue advancement.
      session.completedValue = true;
      session.playingValue = false;
      session.positionValue = outgoing.duration;
      session.states.add(_state(
        song: outgoing,
        queueIndex: 0,
        completed: true,
        playing: false,
        playWhenReady: true,
        position: outgoing.duration,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Cancel before promotion. The deferred completion must now be drained
      // against the still-current outgoing item and advance through the queue.
      session.crossfadeCancelled = true;
      session.crossfadeStatusValue = 'cancelled';
      fadeGate.complete();

      for (var attempt = 0;
          attempt < 160 && provider.currentSong?.id != incoming.id;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(
        provider.currentSong?.id,
        incoming.id,
        reason: 'A cancelled fade must hand the deferred completion to queue advancement.',
      );
      expect(provider.queueIndex, 1);
      expect(session.currentSongValue?.id, incoming.id);
      expect(session.playingValue, isTrue);
      expect(
        session.calls.where((call) => call == 'loadQueue').length,
        2,
        reason: 'The initial load and exactly one completion advance should load a queue.',
      );

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(provider.currentSong?.id, incoming.id);
      expect(provider.queueIndex, 1);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('Pause after crossfade wins over a late Media3 completion callback', () async {
      final session = _FakePlaybackSession(synchronousStates: true);
      final provider = MusicProvider(media3ProviderSession: session);
      final first = _song('late-completion-outgoing');
      final second = _song('late-completion-incoming');
      final third = _song('late-completion-next');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(
        first,
        queue: <Song>[first, second, third],
      ), isTrue);
      await provider.setCrossfadeDuration(500);

      session.positionValue = const Duration(seconds: 178);
      session.states.add(_state(
        song: first,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      for (var attempt = 0;
          attempt < 80 && provider.currentSong?.id != second.id;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(provider.currentSong?.id, second.id);
      expect(session.calls, contains('crossfade:500'));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final playCallsBeforeCompletion =
          session.calls.where((call) => call == 'play').length;
      session.playingValue = false;
      session.completedValue = true;
      session.positionValue = second.duration;
      session.states.add(_state(
        song: second,
        queueIndex: 1,
        completed: true,
        position: second.duration,
      ));
      // The synchronous fake stream starts the handler inline. Its first
      // diagnostic await yields, allowing Pause to supersede that completion.
      await provider.pause();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(session.playingValue, isFalse);
      expect(provider.currentSong?.id, second.id);
      expect(provider.queueIndex, 1);
      expect(
        session.calls.where((call) => call == 'play').length,
        playCallsBeforeCompletion,
        reason: 'A completion callback from the crossfaded track must not restart or advance after Pause.',
      );
      expect(
        session.calls.where((call) => call.startsWith('loadQueue')).length,
        1,
        reason: 'Late completion must not load the next queue item after Pause.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('manual Repeat One remains enabled for both native DJ decks without automatic self-replay', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      try {
        await provider.prepareMedia3ProviderSession();
        await provider.enableDjDualDeckMode();

        await provider.setRepeatMode(PlaybackRepeatMode.one);

        expect(session.djDualDeckModeValue, isTrue);
        expect(provider.repeatMode, PlaybackRepeatMode.one);
        expect(session.repeatModeSet, PlaybackQueueRepeatMode.one);
        expect(session.calls, contains('repeat:one'),
            reason: 'The manual Repeat One command must reach the native dual-deck session.');
        expect(provider.canRepeatSelfHandoff, isFalse,
            reason: 'Repeat One must not schedule the retired automatic DJ self-crossfade.');
        expect(
          session.calls.where((call) =>
              call.startsWith('preloadNext:') || call.startsWith('crossfade:')),
          isEmpty,
          reason: 'Selecting Repeat One must not preload or crossfade the same track automatically.',
        );

        // Native Media3 applies the manual queue repeat mode to both physical
        // deck players; this is independent of automatic mix scheduling.
        await provider.setRepeatMode(PlaybackRepeatMode.off);
        expect(session.repeatModeSet, PlaybackQueueRepeatMode.off);
        expect(session.calls.lastWhere((call) => call.startsWith('repeat:')),
            'repeat:off');
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('stale Media3 repeat snapshot cannot overwrite a pending local Repeat Off command', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final song = _song('repeat-mode-stale-snapshot-fence');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(song, queue: <Song>[song]), isTrue);
      await provider.setRepeatMode(PlaybackRepeatMode.one);

      session.states.add(_state(
        song: song,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 42),
        repeatMode: 'one',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(provider.repeatMode, PlaybackRepeatMode.one);

      final nativeWriteGate = Completer<void>();
      session.repeatModeGate = nativeWriteGate;
      final turningOff = provider.setRepeatMode(PlaybackRepeatMode.off);
      for (var attempt = 0;
          attempt < 100 && !session.calls.contains('repeat:off');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(provider.repeatMode, PlaybackRepeatMode.off);
      expect(session.calls, contains('repeat:off'));

      // This is a delayed snapshot captured before the native Off command
      // completed. It must not resurrect Repeat One or invalidate playback.
      session.states.add(_state(
        song: song,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: const Duration(seconds: 43),
        repeatMode: 'one',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(provider.repeatMode, PlaybackRepeatMode.off);
      expect(provider.currentSong?.id, song.id);
      expect(provider.currentPosition, const Duration(seconds: 43));

      nativeWriteGate.complete();
      await turningOff;
      expect(session.repeatModeSet, PlaybackQueueRepeatMode.off);
      expect(provider.repeatMode, PlaybackRepeatMode.off);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('repeat mode publishes immediately and rapid changes serialize latest native value', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      await provider.prepareMedia3ProviderSession();
      final repeatGate = Completer<void>();
      session.repeatModeGate = repeatGate;
      var notifications = 0;
      provider.addListener(() => notifications++);

      final firstChange = provider.setRepeatMode(PlaybackRepeatMode.all);
      expect(provider.repeatMode, PlaybackRepeatMode.all);
      expect(notifications, 1,
          reason: 'The repeat control must reflect the first tap without waiting for Media3.');
      for (var attempt = 0;
          attempt < 50 && !session.calls.contains('repeat:all');
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(session.calls, contains('repeat:all'));

      final secondChange = provider.setRepeatMode(PlaybackRepeatMode.one);
      expect(provider.repeatMode, PlaybackRepeatMode.one);
      expect(notifications, 2,
          reason: 'A second tap must immediately publish the latest requested mode.');

      repeatGate.complete();
      await Future.wait<void>(<Future<void>>[firstChange, secondChange]);

      expect(session.repeatModeSet, PlaybackQueueRepeatMode.one);
      expect(
        session.calls.where((call) => call == 'repeat:all').length,
        1,
      );
      expect(
        session.calls.lastWhere((call) =>
            call == 'repeat:all' || call == 'repeat:one'),
        'repeat:one',
        reason: 'The last user selection must be the final native repeat command.',
      );

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('clears an empty shadow queue and forwards Media3 audio-session IDs', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final received = <int>[];
      provider.onAndroidSession = received.add;

      await provider.prepareMedia3ProviderSession();
      expect(session.calls, contains('clearQueue'));
      expect(session.calls.indexOf('focus:false'),
          lessThan(session.calls.indexOf('clearQueue')));

      session.audioSessions.add(73);
      await Future<void>.delayed(Duration.zero);
      expect(received, [73]);

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
    });

    test('keeps provider position and speed aligned with canonical Media3 state', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(
        media3ProviderSession: session,
      );
      final song = _song('notification-track');
      await provider.prepareMedia3ProviderSession();
      expect(await provider.playSong(song, queue: <Song>[song]), isTrue);

      // The legacy compatibility players are idle after handoff. Provider
      // observation must nevertheless follow the canonical Media3 session.
      session.playbackSpeedValue = 1.5;
      session.positionValue = const Duration(seconds: 42);
      session.states.add(_state(
        song: song,
        queueIndex: 0,
        playing: true,
        playWhenReady: true,
        position: session.positionValue,
      ));
      await Future<void>.delayed(Duration.zero);

      expect(provider.currentPosition, const Duration(seconds: 42));
      expect(provider.isPlaying, isTrue);
      expect(session.playbackSpeedValue, 1.5,
          reason: 'Provider state must retain the active Media3 playback speed.');

      provider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await session.states.close();
    });

    test('does not mark the session prepared when startup fails', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      // A failed focus-ownership handoff must leave the preparation flag false.
      // The fake throws before any queue or settings mirroring can begin.
      session.calls.clear();
      final failing = _FailingStartSession();
      final failingProvider = MusicProvider(media3ProviderSession: failing);

      await expectLater(
        failingProvider.prepareMedia3ProviderSession(),
        throwsStateError,
      );
      expect(failingProvider.media3ProviderSessionPrepared, isFalse);
      expect(failing.calls, ['start']);

      // Production playback must fail closed rather than lazily constructing
      // EnginePair/just_audio after Media3 startup has failed.
      final failedSong = _song('media3-startup-failure');
      expect(
        await failingProvider.playSong(
          failedSong,
          queue: <Song>[failedSong],
        ),
        isFalse,
      );
      expect(failingProvider.debugLegacyEngineConstructed, isFalse);

      provider.dispose();
      failingProvider.dispose();
      await Future<void>.delayed(Duration.zero);
      await session.audioSessions.close();
      await failing.audioSessions.close();
    });

    test('applies measured PCM DSP profile to the matching active Media3 deck', () async {
      const effectsChannel =
          MethodChannel('com.aetherion.resonate/audio_effects');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(effectsChannel, (call) async {
        calls.add(call);
        if (call.method == 'setLiveDspDeckAnalysisHint') {
          return <String, Object>{'ok': true};
        }
        return null;
      });

      final song = _song('dsp-hint-active-track');
      final profile = DjTrackProfile(
        songId: song.id,
        analysisVersion: DjAnalysis.currentVersion,
        dspAnalysis: const DspAnalysisMetrics(
          samplePeakDb: -2,
          truePeakDb: -1.5,
          rmsDb: -12,
          crestDb: 10,
          bassEnergyDb: -15,
          maxSafeBassDb: 4.5,
        ),
      );
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      provider.configureDjMode(
        beatAlignActive: false,
        analysis: _FakeDspAnalysisService(profile),
      );

      try {
        await provider.prepareMedia3ProviderSession();
        expect(await provider.playSong(song, queue: <Song>[song]), isTrue);
        session.states.add(_state(
          song: song,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          activeDeckId: 'A',
        ));

        for (var attempt = 0;
            attempt < 60 &&
                !calls.any((call) => call.method == 'setLiveDspDeckAnalysisHint');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }

        final hint = calls.singleWhere(
          (call) => call.method == 'setLiveDspDeckAnalysisHint',
        );
        final arguments = Map<String, Object>.from(hint.arguments as Map);
        expect(arguments['deckId'], 'A');
        expect(arguments['songId'], song.id);
        expect(arguments['samplePeakDb'], -2.0);
        expect(arguments['truePeakDb'], -1.5);
        expect(arguments['rmsDb'], -12.0);
        expect(arguments['crestDb'], 10.0);
        expect(arguments['bassEnergyDb'], -15.0);
        expect(arguments['maxSafeBassDb'], 4.5);
      } finally {
        provider.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(effectsChannel, null);
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('approved Media3 DJ transition lookup consumes the exact adjacent pair once', () {
      final provider = MusicProvider();
      const candidate = DjTransitionCandidate(
        kind: DjTransitionKind.phraseBlend,
        outgoingStartMs: 160000,
        incomingStartMs: 12000,
        durationMs: 6000,
        score: 0.9,
        confidence: 0.9,
      );
      const plan = DjExecutionPlan(
        candidate: candidate,
        fallback: true,
        reason: 'insufficient_analysis_confidence',
      );

      provider.setApprovedDjTransitions({
        'outgoing-track\u0000incoming-track': plan,
      });

      expect(
        provider.takeApprovedDjTransition('outgoing-track', 'incoming-track'),
        same(plan),
      );
      expect(
        provider.takeApprovedDjTransition('outgoing-track', 'incoming-track'),
        isNull,
        reason: 'an approved plan is a one-shot handoff token',
      );
      provider.dispose();
    });
    test('manual DJ handoff maps original queue positions to filtered Media3 positions', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-filtered-outgoing');
      final filteredMiddle = _song('manual-filtered-middle');
      final incoming = _song('manual-filtered-incoming');

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(
            outgoing,
            queue: <Song>[outgoing, filteredMiddle, incoming],
          ),
          isTrue,
        );

        // Simulate a native queue that omits a provider-queue entry while
        // retaining the original ordered queue in MusicProvider. Native index
        // 1 therefore represents UI index 2 for this handoff.
        expect(provider.queueIndex, 0);
        session.queue = <Song>[outgoing, incoming];
        await provider.prepareManualDjDeck(incomingQueueIndex: 2);

        expect(session.preloadedIndex, 1);
        expect(
          session.calls,
          contains('preloadNext:${incoming.id}:1:0'),
          reason: 'The native preload must use the filtered playable index.',
        );

        await provider.cuePreparedManualDjDeck(const Duration(seconds: 12));
        expect(
          session.calls,
          contains('seekStandby:12000:${incoming.id}:1'),
          reason: 'Standby cueing must use the same translated native index.',
        );

        await provider.crossfadePreparedManualDjDeck(
          duration: const Duration(seconds: 2),
        );
        expect(session.currentSongValue?.id, incoming.id);
        expect(session.queueIndexValue, 1);
        expect(provider.currentSong?.id, incoming.id);
        expect(
          provider.queueIndex,
          2,
          reason: 'The promoted native item must reconcile to its original UI queue occurrence.',
        );
        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(arbiter.activeOwner, isNull);
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('manual DJ preparation is retired when a queue edit shifts its incoming occurrence', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-queue-edit-outgoing');
      final incoming = _song('manual-queue-edit-incoming');
      final inserted = _song('manual-queue-edit-inserted');

      try {
        expect(
          await provider.playSong(outgoing, queue: <Song>[outgoing, incoming]),
          isTrue,
        );
        await provider.prepareManualDjDeck(incomingQueueIndex: 1);
        expect(provider.hasPreparedManualDjDeck, isTrue);
        expect(arbiter.activeOwner, 'dj_manual_transition');

        // playNext inserts at index 1, shifting the reviewed incoming
        // occurrence to index 2 while native standby still reflects the old
        // queue. The mutation must retire the standby and its retained lease.
        expect(await provider.playNext(inserted), isTrue);
        for (var attempt = 0;
            attempt < 50 && provider.hasPreparedManualDjDeck;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }

        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(arbiter.activeOwner, isNull);
        expect(session.calls, contains('cancelCrossfade'));
        expect(session.calls, contains('clearDeckEqOverlay:standby'));
        expect(provider.currentSong?.id, outgoing.id);
        expect(provider.queue.map((song) => song.id).toList(),
            <String>[outgoing.id, inserted.id, incoming.id]);
      } finally {
        await provider.cancelPreparedManualDjDeck();
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
        await arbiter.close();
      }
    });

    test('manual DJ queue removal invalidates a preload that is still in flight', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-inflight-remove-outgoing');
      final incoming = _song('manual-inflight-remove-incoming');
      final tail = _song('manual-inflight-remove-tail');
      final preloadGate = Completer<void>();
      session.preloadNextGate = preloadGate;

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(
            outgoing,
            queue: <Song>[outgoing, incoming, tail],
          ),
          isTrue,
        );

        final preparation = provider.prepareManualDjDeck(incomingQueueIndex: 1);
        for (var attempt = 0;
            attempt < 50 &&
                !session.calls.any((call) => call.startsWith('preloadNext:'));
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(
          session.calls.any((call) => call.startsWith('preloadNext:')),
          isTrue,
          reason: 'The manual standby preload must be in flight before editing the queue.',
        );
        expect(arbiter.activeOwner, 'dj_manual_transition');
        expect(provider.hasPreparedManualDjDeck, isFalse);

        expect(await provider.removeFromQueue(1), isTrue);
        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(
          arbiter.activeOwner,
          'dj_manual_transition',
          reason: 'The in-flight operation retains authority until it can clean up safely.',
        );
        expect(session.calls, contains('cancelCrossfade'));

        preloadGate.complete();
        await expectLater(preparation, throwsStateError);

        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(arbiter.activeOwner, isNull);
        expect(session.calls, contains('clearDeckEqOverlay:standby'));
        expect(session.crossfadeCancelled, isTrue);
        expect(provider.currentSong?.id, outgoing.id);
        expect(
          provider.queue.map((song) => song.id).toList(),
          <String>[outgoing.id, tail.id],
        );
      } finally {
        if (!preloadGate.isCompleted) preloadGate.complete();
        await provider.cancelPreparedManualDjDeck();
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
        await arbiter.close();
      }
    });

    test('user transport waits for a revoked manual preload to settle and clean up', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-preempt-outgoing');
      final incoming = _song('manual-preempt-incoming');
      final preloadGate = Completer<void>();
      session.preloadNextGate = preloadGate;

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(
            outgoing,
            queue: <Song>[outgoing, incoming],
          ),
          isTrue,
        );

        final preparation = provider.prepareManualDjDeck(incomingQueueIndex: 1);
        final preparationExpectation = expectLater(preparation, throwsStateError);
        for (var attempt = 0;
            attempt < 50 &&
                !session.calls.any((call) => call.startsWith('preloadNext:'));
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(
          session.calls.any((call) => call.startsWith('preloadNext:')),
          isTrue,
          reason: 'Manual preload must be blocked before user transport preempts it.',
        );

        final cancelCountBeforePreemption =
            session.calls.where((call) => call == 'cancelCrossfade').length;
        var userLeaseGranted = false;
        final userLeaseFuture = arbiter.acquire(
          owner: 'user_transport',
          priority: PlaybackControlPriority.userTransport,
        ).then((lease) {
          userLeaseGranted = lease != null;
          return lease;
        });

        for (var attempt = 0;
            attempt < 50 &&
                session.calls.where((call) => call == 'cancelCrossfade').length <=
                    cancelCountBeforePreemption;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(
          session.calls.where((call) => call == 'cancelCrossfade').length,
          greaterThan(cancelCountBeforePreemption),
        );
        expect(
          userLeaseGranted,
          isFalse,
          reason: 'The arbiter must wait for the dispatched native preload to settle.',
        );
        expect(arbiter.activeOwner, isNull);
        expect(provider.hasPreparedManualDjDeck, isFalse);

        preloadGate.complete();
        await preparationExpectation;
        final userLease = await userLeaseFuture;

        expect(userLease, isNotNull);
        expect(arbiter.activeOwner, 'user_transport');
        expect(userLeaseGranted, isTrue);
        final preloadSettledIndex = session.calls.indexOf('preloadNext:settled');
        expect(preloadSettledIndex, greaterThanOrEqualTo(0));
        expect(
          session.calls.lastIndexOf('cancelCrossfade'),
          greaterThan(preloadSettledIndex),
          reason: 'A final standby cancellation must run after native preload settles.',
        );
        expect(
          session.calls.lastIndexOf('clearDeckEqOverlay:standby'),
          greaterThan(preloadSettledIndex),
          reason: 'The standby overlay must be cleared after native preload settles.',
        );
        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(provider.currentSong?.id, outgoing.id);
        await userLease!.release();
      } finally {
        if (!preloadGate.isCompleted) preloadGate.complete();
        await provider.cancelPreparedManualDjDeck();
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
        await arbiter.close();
      }
    });

    test('manual DJ preparation is retired when its incoming queue occurrence is removed', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-remove-outgoing');
      final incoming = _song('manual-remove-incoming');
      final tail = _song('manual-remove-tail');

      try {
        expect(
          await provider.playSong(
            outgoing,
            queue: <Song>[outgoing, incoming, tail],
          ),
          isTrue,
        );
        await provider.prepareManualDjDeck(incomingQueueIndex: 1);
        expect(provider.hasPreparedManualDjDeck, isTrue);
        expect(arbiter.activeOwner, 'dj_manual_transition');

        expect(await provider.removeFromQueue(1), isTrue);
        for (var attempt = 0;
            attempt < 50 && provider.hasPreparedManualDjDeck;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }

        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(arbiter.activeOwner, isNull);
        expect(session.calls, contains('cancelCrossfade'));
        expect(session.calls, contains('clearDeckEqOverlay:standby'));
        expect(provider.currentSong?.id, outgoing.id);
        expect(
          provider.queue.map((song) => song.id).toList(),
          <String>[outgoing.id, tail.id],
        );
      } finally {
        await provider.cancelPreparedManualDjDeck();
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
        await arbiter.close();
      }
    });

    test('manual DJ preparation is retired when its incoming queue occurrence is reordered', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-reorder-outgoing');
      final incoming = _song('manual-reorder-incoming');
      final tail = _song('manual-reorder-tail');

      try {
        expect(
          await provider.playSong(
            outgoing,
            queue: <Song>[outgoing, incoming, tail],
          ),
          isTrue,
        );
        await provider.prepareManualDjDeck(incomingQueueIndex: 1);
        expect(provider.hasPreparedManualDjDeck, isTrue);
        expect(arbiter.activeOwner, 'dj_manual_transition');

        // Move the prepared occurrence behind the tail. Its queue index and
        // ordering no longer match the reviewed standby identity.
        expect(await provider.reorderQueue(1, 3), isTrue);
        for (var attempt = 0;
            attempt < 50 && provider.hasPreparedManualDjDeck;
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }

        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(arbiter.activeOwner, isNull);
        expect(session.calls, contains('cancelCrossfade'));
        expect(session.calls, contains('clearDeckEqOverlay:standby'));
        expect(provider.currentSong?.id, outgoing.id);
        expect(
          provider.queue.map((song) => song.id).toList(),
          <String>[outgoing.id, tail.id, incoming.id],
        );
      } finally {
        await provider.cancelPreparedManualDjDeck();
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
        await arbiter.close();
      }
    });

    test('manual standby lease blocks automatic replacement and cleans up on user preemption', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-lease-outgoing');
      final incoming = _song('manual-lease-incoming');

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(outgoing, queue: <Song>[outgoing, incoming]),
          isTrue,
        );

        await provider.prepareManualDjDeck(incomingQueueIndex: 1);
        expect(provider.hasPreparedManualDjDeck, isTrue);
        expect(session.crossfadeStatus, 'ready');
        final playCallsAfterPrepare =
            session.calls.where((call) => call == 'play').length;
        // Preparing a manual deck may first cancel a stale/previous preload.
        // Only cancellations added by the rejected automatic acquisition
        // would indicate that automatic DJ displaced this prepared deck.
        final cancelCallsAfterPrepare =
            session.calls.where((call) => call == 'cancelCrossfade').length;

        final automaticLease = await arbiter.acquire(
          owner: 'dj_automatic_test',
          priority: PlaybackControlPriority.automatic,
        );
        expect(
          automaticLease,
          isNull,
          reason: 'Automatic DJ must not replace a manually prepared standby deck.',
        );
        expect(provider.hasPreparedManualDjDeck, isTrue);
        expect(
          session.calls.where((call) => call == 'cancelCrossfade').length,
          cancelCallsAfterPrepare,
          reason: 'A denied automatic lease must not cancel the manually prepared standby deck.',
        );

        final userLease = await arbiter.acquire(
          owner: 'user_transport_test',
          priority: PlaybackControlPriority.userTransport,
        );
        expect(userLease, isNotNull);
        expect(
          provider.hasPreparedManualDjDeck,
          isFalse,
          reason: 'User transport must revoke manual standby ownership.',
        );
        expect(session.calls, contains('cancelCrossfade'));
        expect(session.calls, contains('clearDeckEqOverlay:standby'));
        expect(session.calls, contains('deckSpeeds:1.0:1.0'));
        expect(
          session.calls.where((call) => call == 'play').length,
          playCallsAfterPrepare,
          reason: 'Revocation cleanup must not start or restart either deck.',
        );
        await userLease!.release();
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('stale native queue identity retires manual standby before crossfade', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-stale-outgoing');
      final incoming = _song('manual-stale-incoming');
      final replacement = _song('manual-stale-replacement');

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(outgoing, queue: <Song>[outgoing, incoming]),
          isTrue,
        );
        await provider.prepareManualDjDeck(incomingQueueIndex: 1);
        expect(provider.hasPreparedManualDjDeck, isTrue);

        // Simulate a native queue replacement while the previously prepared
        // standby remains marked ready. The old queue index is no longer a
        // valid identity token for the incoming deck.
        session.queue = <Song>[outgoing, replacement];
        session.calls.clear();

        await expectLater(
          provider.crossfadePreparedManualDjDeck(
            duration: const Duration(seconds: 2),
          ),
          throwsStateError,
        );

        expect(
          session.calls.where((call) => call.startsWith('crossfade:')),
          isEmpty,
          reason: 'A stale prepared occurrence must never start a native fade.',
        );
        expect(session.calls, contains('cancelCrossfade'));
        expect(session.calls, contains('clearDeckEqOverlay:standby'));
        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(arbiter.activeOwner, isNull);
        expect(session.currentSongValue, same(outgoing));
        expect(session.queueIndexValue, 0);
      } finally {
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('user transport preemption cancels an in-flight manual crossfade', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-preempt-outgoing');
      final incoming = _song('manual-preempt-incoming');
      final fadeGate = Completer<void>();
      session.crossfadeGate = fadeGate;

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(outgoing, queue: <Song>[outgoing, incoming]),
          isTrue,
        );
        await provider.prepareManualDjDeck(incomingQueueIndex: 1);
        expect(provider.hasPreparedManualDjDeck, isTrue);

        final transition = provider.crossfadePreparedManualDjDeck(
          duration: const Duration(seconds: 2),
        );
        for (var attempt = 0;
            attempt < 50 &&
                !session.calls.any((call) => call.startsWith('crossfade:'));
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(
          session.calls.any((call) => call.startsWith('crossfade:')),
          isTrue,
          reason: 'The manual crossfade must have entered its native operation.',
        );

        final userLease = await arbiter.acquire(
          owner: 'user_transport_during_fade_test',
          priority: PlaybackControlPriority.userTransport,
        );
        expect(userLease, isNotNull);
        expect(
          session.crossfadeCancelled,
          isTrue,
          reason: 'User transport preemption must cancel the in-flight native fade.',
        );
        expect(provider.hasPreparedManualDjDeck, isFalse);
        expect(session.calls, contains('clearDeckEqOverlay:standby'));
        expect(session.calls, contains('deckSpeeds:1.0:1.0'));

        // Let the fake native call return after cancellation. It must not
        // promote the incoming track or retain the manual lease.
        fadeGate.complete();
        await expectLater(transition, throwsStateError);
        expect(session.currentSongValue, same(outgoing));
        expect(session.queueIndexValue, 0);
        expect(arbiter.activeOwner, 'user_transport_during_fade_test');
        await userLease!.release();
        expect(arbiter.activeOwner, isNull);
      } finally {
        if (!fadeGate.isCompleted) fadeGate.complete();
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('provider disposal retires manual standby and releases external arbiter lease', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final provider = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final outgoing = _song('manual-dispose-outgoing');
      final incoming = _song('manual-dispose-incoming');

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(outgoing, queue: <Song>[outgoing, incoming]),
          isTrue,
        );
        await provider.prepareManualDjDeck(incomingQueueIndex: 1);

        expect(provider.hasPreparedManualDjDeck, isTrue);
        expect(arbiter.activeOwner, 'dj_manual_transition');

        provider.dispose();

        expect(
          provider.hasPreparedManualDjDeck,
          isFalse,
          reason: 'Disposal must synchronously invalidate the UI-facing prepared state.',
        );
        for (var attempt = 0; attempt < 50; attempt++) {
          if (arbiter.activeOwner == null && session.disposed) break;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        expect(session.calls, contains('cancelCrossfade'));
        expect(session.calls, contains('clearDeckEqOverlay:standby'));
        expect(session.calls, contains('deckSpeeds:1.0:1.0'));
        expect(arbiter.activeOwner, isNull);
        expect(session.disposed, isTrue);
        expect(
          arbiter.isClosed,
          isFalse,
          reason: 'An injected arbiter remains owned by its caller after provider disposal.',
        );

        final replacementLease = await arbiter.acquire(
          owner: 'post_disposal_controller',
          priority: PlaybackControlPriority.automatic,
        );
        expect(replacementLease, isNotNull);
        await replacementLease!.release();
      } finally {
        provider.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('disposed provider rejects a DJ deck command queued for control authority', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final music = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final revocationGate = Completer<void>();
      final track = _song('dj-command-after-dispose');

      try {
        await music.prepareMedia3ProviderSession();
        final backgroundLease = await arbiter.acquire(
          owner: 'background_dj_test',
          priority: PlaybackControlPriority.background,
          onRevoked: (_) async => revocationGate.future,
        );
        expect(backgroundLease, isNotNull);

        final load = music.loadDjDeck('A', <Song>[track]);
        await Future<void>.delayed(Duration.zero);
        expect(
          arbiter.activeOwner,
          isNull,
          reason: 'The DJ command must be waiting for the current owner cleanup.',
        );

        // Dispose while the higher-priority DJ acquisition is still queued.
        // Once the old owner settles, the acquired lease must not dispatch
        // against the now-disposed provider/session.
        music.dispose();
        revocationGate.complete();

        await expectLater(load, throwsStateError);
        expect(
          session.calls.where((call) => call == 'loadDjDeck:A'),
          isEmpty,
          reason: 'A queued command must not reach native after provider disposal.',
        );
        await backgroundLease!.release();
      } finally {
        if (!revocationGate.isCompleted) revocationGate.complete();
        music.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
        await arbiter.close();
      }
    });

    test('user transport waits for an accepted native DJ deck command to drain', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final music = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final commandGate = Completer<void>();
      final track = _song('dj-command-drain');
      session.djDeckCommandGate = commandGate;

      try {
        await music.prepareMedia3ProviderSession();
        await music.enableDjDualDeckMode();

        final load = music.loadDjDeck('A', <Song>[track]);
        for (var attempt = 0;
            attempt < 50 && !session.calls.contains('loadDjDeck:A');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(
          session.calls,
          contains('loadDjDeck:A'),
          reason: 'The DJ deck load must enter its native operation before preemption.',
        );

        final userLeaseFuture = arbiter.acquire(
          owner: 'user_transport_during_dj_load',
          priority: PlaybackControlPriority.userTransport,
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          arbiter.activeOwner,
          isNull,
          reason: 'User transport must wait while the accepted native deck command drains.',
        );

        commandGate.complete();
        await load;
        final userLease = await userLeaseFuture;
        expect(userLease, isNotNull);
        expect(arbiter.activeOwner, 'user_transport_during_dj_load');
        expect(session.djDeckQueues['A'], <Song>[track]);
        await userLease!.release();
        expect(arbiter.activeOwner, isNull);
      } finally {
        if (!commandGate.isCompleted) commandGate.complete();
        music.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
        await arbiter.close();
      }
    });

    test('crossfader drag retains authority and drains writes on user preemption', () async {
      final session = _FakePlaybackSession();
      final arbiter = PlaybackControlArbiter();
      final music = MusicProvider(
        media3ProviderSession: session,
        playbackControlArbiter: arbiter,
      );
      final writeGate = Completer<void>();
      session.djCrossfaderGate = writeGate;

      try {
        await music.prepareMedia3ProviderSession();
        await music.enableDjDualDeckMode();
        expect(await music.beginDjCrossfaderGesture(), isTrue);
        expect(arbiter.activeOwner, 'dj_deck_operator');

        final write = music.setDjCrossfader(0.35);
        for (var attempt = 0;
            attempt < 50 &&
                !session.calls.contains('setDjCrossfader:0.35');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(session.calls, contains('setDjCrossfader:0.35'));

        final userLeaseFuture = arbiter.acquire(
          owner: 'user_transport',
          priority: PlaybackControlPriority.userTransport,
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          arbiter.activeOwner,
          isNull,
          reason: 'User transport must wait while an accepted native write drains.',
        );

        writeGate.complete();
        await write;
        final userLease = await userLeaseFuture;
        expect(userLease, isNotNull);
        expect(arbiter.activeOwner, 'user_transport');
        await userLease!.release();

        await expectLater(
          music.setDjCrossfader(0.7),
          throwsStateError,
          reason: 'A preempted drag must not reacquire authority after transport ends.',
        );
        expect(
          session.calls.where((call) => call.startsWith('setDjCrossfader:')),
          hasLength(1),
        );

        expect(await music.beginDjCrossfaderGesture(), isTrue);
        await music.setDjCrossfader(0.65);
        expect(session.calls, contains('setDjCrossfader:0.65'));
        await music.endDjCrossfaderGesture();
        expect(arbiter.activeOwner, isNull);
      } finally {
        await music.endDjCrossfaderGesture();
        music.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
        await arbiter.close();
      }
    });

    test('routes deck loop ranges and clear through the DJ session authority', () async {
      final session = _FakePlaybackSession();
      final music = MusicProvider(media3ProviderSession: session);

      try {
        await music.prepareMedia3ProviderSession();
        await music.enableDjDualDeckMode();
        await music.setDjDeckLoopRange(
          deckId: 'B',
          start: const Duration(seconds: 12),
          end: const Duration(seconds: 16),
          expectedMediaId: 'loop-track-b',
        );
        await music.clearDjDeckLoop(deckId: 'B');

        expect(
          session.calls,
          contains('setDjDeckLoopRange:B:12000:16000:loop-track-b'),
        );
        expect(session.calls, contains('clearDjDeckLoop:B'));
      } finally {
        music.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('rejects invalid loop range before sending a deck command', () async {
      final session = _FakePlaybackSession();
      final music = MusicProvider(media3ProviderSession: session);
      try {
        await music.prepareMedia3ProviderSession();
        await music.enableDjDualDeckMode();
        expect(
          () => music.setDjDeckLoopRange(
            deckId: 'A',
            start: const Duration(seconds: 4),
            end: const Duration(seconds: 4),
            expectedMediaId: 'loop-track-a',
          ),
          throwsArgumentError,
        );
        expect(
          session.calls.where((call) => call.startsWith('setDjDeckLoopRange:')),
          isEmpty,
        );
      } finally {
        music.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('clearing a physical deck EQ resets its published control state', () async {
      final session = _FakePlaybackSession();
      final music = MusicProvider(media3ProviderSession: session);

      try {
        await music.prepareMedia3ProviderSession();
        await music.enableDjDualDeckMode();
        await music.setDjDeckEq(deckId: 'A', gainsDb: const [4.0, -3.0, 1.5]);
        expect(music.djDeckEqGains('A'), const [4.0, -3.0, 1.5]);

        await music.clearDjDeckEq(deckId: 'A');

        expect(music.djDeckEqGains('A'), const [0.0, 0.0, 0.0]);
        expect(session.calls, contains('clearDjDeckEq:A'));
      } finally {
        music.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('partial DJ session initialization rolls back and restores Player state', () async {
      final session = _FakePlaybackSession();
      final music = MusicProvider(media3ProviderSession: session);
      final first = _song('rollback-first');
      final second = _song('rollback-second');

      try {
        await music.prepareMedia3ProviderSession();
        expect(
          await music.playSong(second, queue: <Song>[first, second]),
          isTrue,
        );
        session.positionValue = const Duration(seconds: 31);
        session.playingValue = true;
        session.throwOnClearDjDeckOnce = true;

        await expectLater(
          music.beginDjSession(),
          throwsA(isA<StateError>()),
        );

        expect(session.djDualDeckModeValue, isFalse,
            reason: 'A failed partial initialization must disable native DJ mode.');
        expect(session.djDeckQueues, isEmpty,
            reason: 'Rollback must clear any partially initialized DJ deck.');
        expect(session.queue.map((song) => song.id), ['rollback-first', 'rollback-second']);
        expect(session.loadedIndex, 1);
        expect(session.currentSongValue?.id, 'rollback-second');
        expect(session.positionValue, const Duration(seconds: 31));
        expect(session.playingValue, isFalse,
            reason: 'Rollback restores Player paused; it must not autoplay.');
        expect(session.focusHandling, isTrue);
        expect(session.calls, contains('disableDjDualDeckMode'));

        // The failed attempt must release its lifecycle snapshot so a fresh
        // DJ session can begin without being blocked by stale recovery state.
        await music.beginDjSession();
        expect(session.djDualDeckModeValue, isTrue);
        await music.endDjSession();
        expect(session.djDualDeckModeValue, isFalse);
      } finally {
        music.dispose();
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('failed DJ teardown retains Player snapshot for a later safe retry', () async {
      final session = _FakePlaybackSession();
      final music = MusicProvider(media3ProviderSession: session);
      final first = _song('retry-first');
      final second = _song('retry-second');

      try {
        await music.prepareMedia3ProviderSession();
        expect(
          await music.playSong(second, queue: <Song>[first, second]),
          isTrue,
        );
        session.positionValue = const Duration(seconds: 52);
        await music.beginDjSession();
        await music.loadDjDeck('A', <Song>[first]);
        await music.loadDjDeck('B', <Song>[second]);
        session.throwOnDisableDjModeOnce = true;
        final loadQueueCallsBeforeTeardown =
            session.calls.where((call) => call == 'loadQueue').length;

        await expectLater(
          music.endDjSession(),
          throwsA(isA<StateError>()),
        );

        expect(session.djDualDeckModeValue, isTrue,
            reason: 'Native DJ mode must remain authoritative after failed teardown.');
        expect(
          session.calls.where((call) => call == 'loadQueue').length,
          loadQueueCallsBeforeTeardown,
          reason: 'Player restoration must not be dispatched while native DJ mode is active.',
        );
        expect(session.queue.map((song) => song.id), ['retry-first', 'retry-second'],
            reason: 'The fake session retains its original Player queue until a restoration load is dispatched.');
        expect(session.djDeckQueues, isEmpty,
            reason: 'Deck cleanup may complete, but the mode still blocks Player restoration.');

        await music.endDjSession();

        expect(session.calls.where((call) => call == 'loadQueue').length,
            loadQueueCallsBeforeTeardown + 1,
            reason: 'A safe retry must dispatch exactly one Player queue restoration.');
        expect(session.djDualDeckModeValue, isFalse);
        expect(session.queue.map((song) => song.id), ['retry-first', 'retry-second']);
        expect(session.loadedIndex, 1);
        expect(session.currentSongValue?.id, 'retry-second');
        expect(session.positionValue, const Duration(seconds: 52));
        expect(session.playingValue, isFalse);
        expect(session.focusHandling, isTrue);
      } finally {
        music.dispose();
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('DJ session exit restores Player queue, selected occurrence and paused position', () async {
      final session = _FakePlaybackSession();
      final music = MusicProvider(media3ProviderSession: session);
      final first = _song('return-first');
      final second = _song('return-second');

      try {
        await music.prepareMedia3ProviderSession();
        expect(
          await music.playSong(second, queue: <Song>[first, second]),
          isTrue,
        );
        session.positionValue = const Duration(seconds: 47);
        session.playingValue = true;

        await music.beginDjSession();

        expect(session.djDualDeckModeValue, isTrue);
        expect(session.playingValue, isFalse);
        expect(session.djDeckQueues, isEmpty);
        expect(music.queue.map((song) => song.id), ['return-first', 'return-second']);

        await music.loadDjDeck('A', <Song>[first]);
        await music.loadDjDeck('B', <Song>[second]);
        await music.endDjSession();

        expect(session.djDualDeckModeValue, isFalse);
        expect(session.queue.map((song) => song.id), ['return-first', 'return-second']);
        expect(session.loadedIndex, 1);
        expect(session.currentSongValue?.id, 'return-second');
        expect(session.positionValue, const Duration(seconds: 47));
        expect(session.playingValue, isFalse,
            reason: 'Returning to Player restores its queue paused; it must not autoplay.');
        expect(session.calls, contains('disableDjDualDeckMode'));
        expect(session.calls, contains('focus:true'));
      } finally {
        music.dispose();
        await session.audioSessions.close();
        await session.states.close();
      }
    });


    test('queue reorder during native fade cancels the retired target without promoting it', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final outgoing = _song('stale-target-outgoing');
      final incoming = _song('stale-target-incoming');
      final replacement = _song('stale-target-replacement');
      final fadeGate = Completer<void>();
      session.crossfadeGate = fadeGate;

      try {
        await provider.prepareMedia3ProviderSession();
        expect(
          await provider.playSong(
            outgoing,
            queue: <Song>[outgoing, incoming, replacement],
          ),
          isTrue,
        );
        await provider.setCrossfadeDuration(500);

        session.positionValue = const Duration(seconds: 178);
        session.states.add(_state(
          song: outgoing,
          queueIndex: 0,
          playing: true,
          playWhenReady: true,
          position: session.positionValue,
        ));
        for (var attempt = 0;
            attempt < 120 &&
                !session.calls.any((call) => call.startsWith('crossfade:'));
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(session.calls, contains('crossfade:500'));
        expect(session.currentSongValue?.id, outgoing.id);

        // Move the old target behind a different immediate successor while
        // the native fade command is still awaiting its completion callback.
        expect(await provider.reorderQueue(2, 1), isTrue);
        expect(provider.queue[1].id, replacement.id);
        for (var attempt = 0;
            attempt < 80 && !session.calls.contains('cancelCrossfade');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(
          session.calls,
          contains('cancelCrossfade'),
          reason: 'A queue edit must retire the native fade aimed at the old occurrence.',
        );

        if (!fadeGate.isCompleted) fadeGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(session.currentSongValue?.id, outgoing.id);
        expect(provider.currentSong?.id, outgoing.id);
        expect(provider.queueIndex, 0);
        expect(provider.queue[1].id, replacement.id);
        expect(session.crossfadeStatus, 'cancelled');
        expect(
          session.calls.where((call) => call == 'loadQueue').length,
          1,
          reason: 'Stale-target recovery must not reload or promote the retired incoming track.',
        );
      } finally {
        if (!fadeGate.isCompleted) fadeGate.complete();
        provider.dispose();
        await Future<void>.delayed(Duration.zero);
        await session.audioSessions.close();
        await session.states.close();
      }
    });


    test('previous does not refresh track leveling after provider disposal', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final previousGate = Completer<void>();
      session.previousGate = previousGate;

      try {
        final first = _song('previous-disposal-first');
        final second = _song('previous-disposal-second');
        expect(await provider.playSong(
          second,
          queue: <Song>[first, second],
          startIndex: 1,
        ), isTrue);
        final previous = provider.previousSong();
        for (var attempt = 0;
            attempt < 50 && !session.calls.contains('previous_waiting');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(session.calls, contains('previous_waiting'));
        provider.dispose();
        final gainWritesAtDisposal =
            session.calls.where((call) => call == 'gainFactors').length;
        previousGate.complete();
        await previous;
        expect(
          session.calls.where((call) => call == 'gainFactors').length,
          gainWritesAtDisposal,
          reason: 'A stale previous continuation must not start track-leveling work.',
        );
      } finally {
        if (!previousGate.isCompleted) previousGate.complete();
        provider.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('stop does not write audio focus after provider disposal', () async {
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final stopGate = Completer<void>();
      session.stopGate = stopGate;

      try {
        expect(await provider.playSong(_song('stop-disposal-race')), isTrue);
        final stop = provider.stop();
        for (var attempt = 0;
            attempt < 50 && !session.calls.contains('stop_waiting');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(session.calls, contains('stop_waiting'));
        provider.dispose();
        final focusWritesAtDisposal =
            session.calls.where((call) => call == 'focus:false').length;
        stopGate.complete();
        await stop;
        expect(
          session.calls.where((call) => call == 'focus:false').length,
          focusWritesAtDisposal,
          reason: 'A stale stop continuation must not write focus state after disposal.',
        );
      } finally {
        if (!stopGate.isCompleted) stopGate.complete();
        provider.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
      }
    });

    test('pause does not issue post-disposal native writes when pause is in flight', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'audio_focus_pause_resume_fade_enabled': false,
      });
      final session = _FakePlaybackSession();
      final provider = MusicProvider(media3ProviderSession: session);
      final pauseGate = Completer<void>();
      session.pauseGate = pauseGate;

      try {
        await provider.prepareMedia3ProviderSession();
        expect(await provider.playSong(_song('pause-disposal-race')), isTrue);

        final pause = provider.pause();
        for (var attempt = 0;
            attempt < 50 && !session.calls.contains('pause_waiting');
            attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        expect(session.calls, contains('pause_waiting'));

        provider.dispose();
        // Disposal itself is allowed to disable focus. Capture its teardown
        // writes so this assertion isolates any stale pause continuation.
        final focusWritesAtDisposal =
            session.calls.where((call) => call == 'focus:false').length;
        pauseGate.complete();
        await pause;

        expect(
          session.calls.where((call) => call == 'focus:false').length,
          focusWritesAtDisposal,
          reason: 'A pause continuation must not write focus state after disposal.',
        );
        expect(
          session.calls.where((call) => call == 'refreshState'),
          isEmpty,
          reason: 'A pause continuation must not refresh a disposed native session.',
        );
      } finally {
        if (!pauseGate.isCompleted) pauseGate.complete();
        provider.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await session.audioSessions.close();
        await session.states.close();
      }
    });

  });
}

class _PitchCapableFakePlaybackSession extends _FakePlaybackSession
    implements PlaybackPitchSession {
  double? pitchValue;

  @override
  Future<void> setPlaybackPitch(double pitch) async {
    pitchValue = pitch;
    calls.add('pitch:$pitch');
  }
}

class _FailingStartSession extends _FakePlaybackSession {
  @override
  Future<void> start() async {
    calls.add('start');
    throw StateError('simulated Media3 startup failure');
  }
}
