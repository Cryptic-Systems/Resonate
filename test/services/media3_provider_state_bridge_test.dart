import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/media3_playback_runtime.dart';
import 'package:resonate/services/media3_provider_state_bridge.dart';
import 'package:resonate/services/playback_backend.dart';
import 'package:resonate/services/playback_snapshot.dart';

Song _song(String id) => Song(
      id: id,
      title: id,
      artist: 'Artist',
      album: 'Album',
      filePath: '/music/$id.mp3',
      duration: const Duration(minutes: 3),
      dateAdded: DateTime.utc(2026, 1, 1),
    );

PlaybackSnapshot _snapshot({
  String? mediaId,
  int index = 0,
  bool playing = false,
  int? audioSessionId,
  int? standbyAudioSessionId,
  String repeatMode = 'off',
  bool shuffleModeEnabled = false,
  Duration bufferedPosition = Duration.zero,
  bool buffering = false,
  bool completed = false,
  bool auxiliarySoundPlaying = false,
  bool voiceCuePlaying = false,
  String activeDeckId = 'A',
  String crossfadeStatus = 'idle',
  double crossfadeProgress = 0.0,
  double activeDeckVolume = 1.0,
  double standbyDeckVolume = 0.0,
  String? incomingMediaId,
  bool incomingReady = false,
  Duration incomingPosition = Duration.zero,
  int audioUnderrunCountA = 0,
  int audioUnderrunCountB = 0,
  String? lastUnderrunDeck,
  int lastUnderrunBufferSizeFrames = 0,
  int lastUnderrunBufferSizeMs = 0,
  int lastUnderrunElapsedSinceFeedMs = 0,
  int lastUnderrunElapsedRealtimeMs = 0,
  Map<String, Object?> scratchDiagnosticsA = const <String, Object?>{},
  Map<String, Object?> scratchDiagnosticsB = const <String, Object?>{},
  bool djDualDeckMode = false,
  double djCrossfaderPosition = 0.5,
  PlaybackDeckSnapshot? deckA,
  PlaybackDeckSnapshot? deckB,
}) =>
    PlaybackSnapshot(
      connected: true,
      isPlaying: playing,
      isReady: true,
      playWhenReady: playing,
      position: const Duration(seconds: 18),
      bufferedPosition: bufferedPosition,
      isBuffering: buffering,
      isCompleted: completed,
      auxiliarySoundPlaying: auxiliarySoundPlaying,
      voiceCuePlaying: voiceCuePlaying,
      duration: const Duration(minutes: 3),
      mediaId: mediaId,
      title: mediaId,
      artist: 'Artist',
      album: 'Album',
      currentQueueIndex: index,
      queueLength: 1,
      volume: 1,
      audioSessionId: audioSessionId,
      standbyAudioSessionId: standbyAudioSessionId,
      activeDeckId: activeDeckId,
      crossfadeStatus: crossfadeStatus,
      crossfadeProgress: crossfadeProgress,
      activeDeckVolume: activeDeckVolume,
      standbyDeckVolume: standbyDeckVolume,
      incomingMediaId: incomingMediaId,
      incomingReady: incomingReady,
      incomingPosition: incomingPosition,
      djDualDeckMode: djDualDeckMode,
      djCrossfaderPosition: djCrossfaderPosition,
      deckA: deckA,
      deckB: deckB,
      audioUnderrunCountA: audioUnderrunCountA,
      audioUnderrunCountB: audioUnderrunCountB,
      lastUnderrunDeck: lastUnderrunDeck,
      lastUnderrunBufferSizeFrames: lastUnderrunBufferSizeFrames,
      lastUnderrunBufferSizeMs: lastUnderrunBufferSizeMs,
      lastUnderrunElapsedSinceFeedMs: lastUnderrunElapsedSinceFeedMs,
      lastUnderrunElapsedRealtimeMs: lastUnderrunElapsedRealtimeMs,
      scratchDiagnosticsA: scratchDiagnosticsA,
      scratchDiagnosticsB: scratchDiagnosticsB,
      repeatMode: repeatMode,
      shuffleModeEnabled: shuffleModeEnabled,
      hasError: false,
      error: null,
    );

class _Backend implements PlaybackBackend {
  final StreamController<PlaybackSnapshot> controller =
      StreamController<PlaybackSnapshot>.broadcast();
  PlaybackSnapshot value = _snapshot();

  @override
  Stream<PlaybackSnapshot> get states => controller.stream;
  @override
  Future<PlaybackSnapshot> currentState() async => value;
  @override
  Future<void> loadQueue(List<Song> songs, {int startIndex = 0}) async {
    value = _snapshot(
      mediaId: songs[startIndex].id,
      index: startIndex,
      audioSessionId: value.audioSessionId,
    );
  }

  @override
  Future<void> clearQueue() async {
    value = _snapshot(mediaId: null, index: -1);
  }
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> next() async {}
  @override
  Future<void> previous() async {}
  @override
  Future<void> setVolume(double value) async {}
  @override
  Future<void> setGainFactors({
    double? trackLevel,
    double? preamp,
    double? sleepFade,
    double? focusDuck,
  }) async {}
  @override
  Future<void> setRepeatMode(PlaybackQueueRepeatMode mode) async {}
  @override
  Future<void> setShuffleMode(bool enabled) async {}
}

void main() {
  group('Media3ProviderStateBridge', () {
    late _Backend backend;
    late Media3PlaybackRuntime runtime;
    late Media3ProviderStateBridge bridge;

    setUp(() async {
      backend = _Backend();
      runtime = Media3PlaybackRuntime(backend);
      await runtime.connect();
      bridge = Media3ProviderStateBridge(runtime);
    });

    tearDown(() async {
      await bridge.dispose();
      await runtime.dispose();
      await backend.controller.close();
    });

    test('projects live standby readiness, identity and position', () async {
      await runtime.loadQueue([_song('outgoing')]);
      backend.value = _snapshot(
        mediaId: 'outgoing',
        activeDeckId: 'B',
        crossfadeStatus: 'ready',
        incomingMediaId: 'incoming',
        incomingReady: true,
        incomingPosition: const Duration(seconds: 12),
        auxiliarySoundPlaying: true,
        voiceCuePlaying: true,
      );
      backend.controller.add(backend.value);
      await Future<void>.delayed(Duration.zero);
      await bridge.start();

      expect(bridge.current.activeDeckId, 'B');
      expect(bridge.current.incomingMediaId, 'incoming');
      expect(bridge.current.incomingReady, isTrue);
      expect(bridge.current.incomingPosition, const Duration(seconds: 12));
      expect(bridge.current.auxiliarySoundPlaying, isTrue);
      expect(bridge.current.voiceCuePlaying, isTrue);
    });

    test('projects per-deck scratch diagnostics from the native snapshot', () async {
      await runtime.loadQueue([_song('track-1')]);
      // Queue loading replaces the backend's prior snapshot. Inject the
      // diagnostic readback afterwards, then refresh the runtime projection.
      backend.value = _snapshot(
        mediaId: 'track-1',
        scratchDiagnosticsA: const {
          'processorPresent': true,
          'timestampMatches': 100,
          'renderedBlocks': 25,
        },
        scratchDiagnosticsB: const {
          'processorPresent': false,
        },
      );
      await runtime.refreshState();
      await bridge.start();

      expect(bridge.current.scratchDiagnosticsA['processorPresent'], isTrue);
      expect(bridge.current.scratchDiagnosticsA['timestampMatches'], 100);
      expect(bridge.current.scratchDiagnosticsA['renderedBlocks'], 25);
      expect(bridge.current.scratchDiagnosticsB['processorPresent'], isFalse);
    });

    test('projects reconciled Media3 state without optimistic changes', () async {
      backend.value = _snapshot(mediaId: 'track-1', audioSessionId: 37);
      await runtime.loadQueue([_song('track-1')]);
      await bridge.start();

      expect(bridge.current.currentSong?.id, 'track-1');
      expect(bridge.current.queueIndex, 0);
      expect(bridge.current.isPlaying, isFalse);
      expect(bridge.current.position, const Duration(seconds: 18));
      expect(bridge.current.connected, isTrue);
      expect(bridge.current.isReady, isTrue);
      expect(bridge.current.playWhenReady, isFalse);
      expect(bridge.current.mediaId, 'track-1');
      expect(bridge.current.queueLength, 1);
      expect(bridge.current.volume, 1.0);
      expect(bridge.current.duration, const Duration(minutes: 3));
      expect(bridge.current.audioSessionId, 37);
      expect(bridge.current.standbyAudioSessionId, isNull);
      expect(bridge.current.repeatMode, 'off');
      expect(bridge.current.shuffleModeEnabled, isFalse);
    });

    test('forwards later native state updates including deck session changes', () async {
      await runtime.loadQueue([_song('track-1')]);
      await bridge.start();

      final nextState = bridge.states.first;
      backend.controller.add(_snapshot(
        mediaId: 'track-1',
        playing: true,
        audioSessionId: 42,
        standbyAudioSessionId: 43,
        repeatMode: 'one',
        shuffleModeEnabled: true,
      ));

      final projected = await nextState;
      expect(projected.currentSong?.id, 'track-1');
      expect(projected.isPlaying, isTrue);
      expect(projected.position, const Duration(seconds: 18));
      expect(projected.isReady, isTrue);
      expect(projected.playWhenReady, isTrue);
      expect(projected.mediaId, 'track-1');
      expect(projected.queueLength, 1);
      expect(projected.audioSessionId, 42);
      expect(projected.standbyAudioSessionId, 43);
      expect(projected.repeatMode, 'one');
      expect(projected.shuffleModeEnabled, isTrue);
    });

    test('projects persistent physical A/B deck telemetry and crossfader', () async {
      await runtime.loadQueue([_song('track-a')]);
      backend.value = _snapshot(
        mediaId: 'track-a',
        djDualDeckMode: true,
        djCrossfaderPosition: 0.35,
        deckA: const PlaybackDeckSnapshot(
          deckId: 'A',
          mediaId: 'track-a',
          title: 'Deck A',
          artist: 'Artist A',
          position: Duration(seconds: 10),
          duration: Duration(minutes: 3),
          isPlaying: true,
          volume: 0.8,
          audioSessionId: 51,
        ),
        deckB: const PlaybackDeckSnapshot(
          deckId: 'B',
          mediaId: 'track-b',
          title: 'Deck B',
          artist: 'Artist B',
          position: Duration(seconds: 4),
          duration: Duration(minutes: 4),
          isPlaying: false,
          volume: 0.3,
          audioSessionId: 52,
        ),
      );
      backend.controller.add(backend.value);
      await Future<void>.delayed(Duration.zero);
      await bridge.start();

      expect(bridge.current.djDualDeckMode, isTrue);
      expect(bridge.current.djCrossfaderPosition, 0.35);
      expect(bridge.current.deckA?.mediaId, 'track-a');
      expect(bridge.current.deckA?.isPlaying, isTrue);
      expect(bridge.current.deckA?.audioSessionId, 51);
      expect(bridge.current.deckB?.mediaId, 'track-b');
      expect(bridge.current.deckB?.isPlaying, isFalse);
      expect(bridge.current.deckB?.volume, 0.3);
    });

    test('projects native crossfade phase and both physical deck gains', () async {
      await bridge.start();
      final fading = bridge.states.first;
      backend.value = _snapshot(
        mediaId: 'track-1',
        playing: true,
        activeDeckId: 'B',
        crossfadeStatus: 'fading',
        crossfadeProgress: 0.5,
        activeDeckVolume: 0.7071,
        standbyDeckVolume: 0.7071,
      );
      backend.controller.add(backend.value);
      final projected = await fading;
      expect(projected.activeDeckId, 'B');
      expect(projected.crossfadeStatus, 'fading');
      expect(projected.crossfadeProgress, 0.5);
      expect(projected.activeDeckVolume, 0.7071);
      expect(projected.standbyDeckVolume, 0.7071);
    });

    test('projects per-deck underrun counters and last native underrun context', () async {
      await runtime.loadQueue([_song('track-1')]);
      backend.value = _snapshot(
        mediaId: 'track-1',
        activeDeckId: 'B',
        audioUnderrunCountA: 2,
        audioUnderrunCountB: 1,
        lastUnderrunDeck: 'B',
        lastUnderrunBufferSizeFrames: 4096,
        lastUnderrunBufferSizeMs: 84,
        lastUnderrunElapsedSinceFeedMs: 126,
        lastUnderrunElapsedRealtimeMs: 987654,
      );
      backend.controller.add(backend.value);
      await Future<void>.delayed(Duration.zero);
      await bridge.start();

      expect(bridge.current.audioUnderrunCountA, 2);
      expect(bridge.current.audioUnderrunCountB, 1);
      expect(bridge.current.lastUnderrunDeck, 'B');
      expect(bridge.current.lastUnderrunBufferSizeFrames, 4096);
      expect(bridge.current.lastUnderrunBufferSizeMs, 84);
      expect(bridge.current.lastUnderrunElapsedSinceFeedMs, 126);
      expect(bridge.current.lastUnderrunElapsedRealtimeMs, 987654);
    });

    test('projects the active physical A/B deck identity', () async {
      await bridge.start();
      final deckB = bridge.states.first;
      backend.value = _snapshot(mediaId: 'track-1', activeDeckId: 'B');
      backend.controller.add(backend.value);
      expect((await deckB).activeDeckId, 'B');
      expect(bridge.current.activeDeckId, 'B');
    });

    test('projects buffering, buffered position, and completion state', () async {
      await runtime.loadQueue([_song('track-1')]);
      final bufferingUpdate = runtime.states.first;
      backend.value = _snapshot(
        mediaId: 'track-1',
        bufferedPosition: const Duration(seconds: 52),
        buffering: true,
      );
      backend.controller.add(backend.value);
      await bufferingUpdate;
      await bridge.start();

      expect(bridge.current.isBuffering, isTrue);
      expect(bridge.current.isCompleted, isFalse);
      expect(bridge.current.bufferedPosition, const Duration(seconds: 52));

      final completedState = bridge.states.first;
      backend.controller.add(_snapshot(
        mediaId: 'track-1',
        bufferedPosition: const Duration(minutes: 3),
        completed: true,
      ));
      final projected = await completedState;
      expect(projected.isBuffering, isFalse);
      expect(projected.isCompleted, isTrue);
      expect(projected.bufferedPosition, const Duration(minutes: 3));
    });

    test('start is idempotent and disposal stops projection', () async {
      await bridge.start();
      await bridge.start();

      final first = bridge.states.first;
      backend.controller.add(_snapshot(mediaId: 'track-1', playing: true));
      expect((await first).isPlaying, isTrue);

      await bridge.dispose();
      await expectLater(bridge.start(), throwsStateError);
    });
  });
}