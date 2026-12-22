import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/media3_playback_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Media3PlaybackState.fromMap', () {
    test('parses a normal native state snapshot', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'connected': true,
        'isPlaying': true,
        'playbackState': 3,
        'auxiliarySoundPlaying': true,
        'voiceCuePlaying': true,
        'playWhenReady': true,
        'positionMs': 1250,
        'durationMs': 9000,
        'mediaId': 'content://media/track/1',
        'volume': 0.65,
        'audioSessionId': 37,
        'activeOutputRoute': {
          'deckId': 'B',
          'routeDeviceId': 105,
          'deviceType': 'bluetooth_a2dp',
          'deviceName': 'Bluetooth headphones',
        },
        'standbyAudioSessionId': 42,
        'activeDeckId': 'B',
        'crossfadeStatus': 'fading',
        'crossfadeProgress': 0.5,
        'activeDeckVolume': 0.7071,
        'standbyDeckVolume': 0.7071,
        'activeSpeed': 1.04,
        'activePitch': 1.0,
        'standbySpeed': 0.97,
        'standbyPitch': 0.97,
        'incomingMediaId': 'track-incoming',
        'incomingReady': true,
        'incomingPositionMs': 4567,
        'repeatMode': 'all',
        'shuffleModeEnabled': true,
        'hasError': false,
        'error': null,
      });

      expect(state.connected, isTrue);
      expect(state.isPlaying, isTrue);
      expect(state.auxiliarySoundPlaying, isTrue);
      expect(state.voiceCuePlaying, isTrue);
      expect(state.playbackState, 3);
      expect(state.position, const Duration(milliseconds: 1250));
      expect(state.duration, const Duration(milliseconds: 9000));
      expect(state.mediaId, 'content://media/track/1');
      expect(state.volume, 0.65);
      expect(state.audioSessionId, 37);
      expect(state.activeOutputRoute, {
        'deckId': 'B',
        'routeDeviceId': 105,
        'deviceType': 'bluetooth_a2dp',
        'deviceName': 'Bluetooth headphones',
      });
      expect(state.standbyAudioSessionId, 42);
      expect(state.activeDeckId, 'B');
      expect(state.crossfadeStatus, 'fading');
      expect(state.crossfadeProgress, 0.5);
      expect(state.activeDeckVolume, 0.7071);
      expect(state.standbyDeckVolume, 0.7071);
      expect(state.activeDeckSpeed, 1.04);
      expect(state.activeDeckPitch, 1.0);
      expect(state.standbyDeckSpeed, 0.97);
      expect(state.standbyDeckPitch, 0.97);
      expect(state.incomingMediaId, 'track-incoming');
      expect(state.incomingReady, isTrue);
      expect(state.incomingPosition, const Duration(milliseconds: 4567));
      expect(state.repeatMode, 'all');
      expect(state.shuffleModeEnabled, isTrue);
      expect(state.hasError, isFalse);
    });

    test('parses native isolated transition preview telemetry', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'transitionPreview': <Object?, Object?>{
          'active': true,
          'sessionId': 7,
          'mode': 'transition',
          'strategy': 'safeCrossfade',
          'positionMs': 2350,
          'durationMs': 6500,
          'outgoingPositionMs': 2350,
          'incomingPositionMs': 2350,
          'isPlaying': true,
          'isPaused': false,
          'progress': 0.3615,
        },
      });

      expect(state.transitionPreview['active'], isTrue);
      expect(state.transitionPreview['sessionId'], 7);
      expect(state.transitionPreview['mode'], 'transition');
      expect(state.transitionPreview['strategy'], 'safeCrossfade');
      expect(state.transitionPreview['positionMs'], 2350);
      expect(state.transitionPreview['durationMs'], 6500);
      expect(state.transitionPreview['outgoingPositionMs'], 2350);
      expect(state.transitionPreview['incomingPositionMs'], 2350);
      expect(state.transitionPreview['isPlaying'], isTrue);
      expect(state.transitionPreview['isPaused'], isFalse);
    });

    test('parses asynchronous Transition Studio preview failure telemetry', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'transitionPreview': <Object?, Object?>{
          'active': false,
          'sessionId': null,
          'lastFailureSessionId': 42,
          'lastFailureKind': 'prepare_timeout',
          'lastFailure': 'Timed out while preparing preview audio.',
        },
      });

      expect(state.transitionPreview['active'], isFalse);
      expect(state.transitionPreview['lastFailureSessionId'], 42);
      expect(state.transitionPreview['lastFailureKind'], 'prepare_timeout');
      expect(state.transitionPreview['lastFailure'],
          'Timed out while preparing preview audio.');
    });

    test('parses persistent DJ physical deck telemetry and crossfader', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'djDualDeckMode': true,
        'djCrossfaderPosition': 0.25,
        'deckA': <Object?, Object?>{
          'mediaId': 'track-a',
          'title': 'Deck A Track',
          'artist': 'Artist A',
          'positionMs': 12500,
          'durationMs': 240000,
          'isPlaying': true,
          'playWhenReady': true,
          'playbackState': 3,
          'mediaItemCount': 1,
          'volume': 0.9,
          'channelGain': 0.82,
          'speed': 1.02,
          'pitch': 1.0,
          'audioSessionId': 41,
          'loopActive': true,
          'loopStartMs': 12000,
          'loopEndMs': 16000,
        },
        'deckB': <Object?, Object?>{
          'mediaId': 'track-b',
          'title': 'Deck B Track',
          'artist': 'Artist B',
          'positionMs': 3000,
          'durationMs': 180000,
          'isPlaying': false,
          'playWhenReady': false,
          'playbackState': 2,
          'mediaItemCount': 1,
          'volume': 0.2,
          'speed': 0.98,
          'pitch': 0.98,
          'audioSessionId': 42,
        },
      });

      expect(state.djDualDeckMode, isTrue);
      expect(state.djCrossfaderPosition, 0.25);
      expect(state.deckA?.mediaId, 'track-a');
      expect(state.deckA?.title, 'Deck A Track');
      expect(state.deckA?.isPlaying, isTrue);
      expect(state.deckA?.position, const Duration(milliseconds: 12500));
      expect(state.deckA?.audioSessionId, 41);
      expect(state.deckA?.channelGain, 0.82);
      expect(state.deckA?.loopActive, isTrue);
      expect(state.deckA?.loopStart, const Duration(milliseconds: 12000));
      expect(state.deckA?.loopEnd, const Duration(milliseconds: 16000));
      expect(state.deckB?.mediaId, 'track-b');
      expect(state.deckB?.isPlaying, isFalse);
      expect(state.deckB?.speed, 0.98);
      expect(state.deckB?.volume, 0.2);
    });

    test('leaves missing or malformed native deck parameters unavailable', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'activeSpeed': double.nan,
        'activePitch': 'unknown',
        'standbySpeed': double.infinity,
      });

      expect(state.activeDeckSpeed, isNull);
      expect(state.activeDeckPitch, isNull);
      expect(state.standbyDeckSpeed, isNull);
      expect(state.standbyDeckPitch, isNull);
    });

    test('parses native underrun counters and timing context', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'positionMs': 43210,
        'audioDiagnostics': <Object?, Object?>{
          'underrunCountA': 2,
          'underrunCountB': 1,
          'lastUnderrunDeck': 'B',
          'lastUnderrunBufferSizeFrames': 4096,
          'lastUnderrunBufferSizeMs': 84,
          'lastUnderrunElapsedSinceFeedMs': 126,
          'lastUnderrunElapsedRealtimeMs': 987654,
          'lastUnderrunContext': <String, Object?>{
            'mediaId': 'track-b',
            'positionMs': 43210,
            'bufferedPositionMs': 51000,
            'playbackState': 3,
            'isPlaying': true,
            'playWhenReady': true,
            'playbackSpeed': 1.04,
            'audioSessionId': 42,
            'routeDeviceId': 7,
            'routeSampleRate': 48000,
            'routeChannelCount': 2,
            'activeDeckIdAtEvent': 'A',
            'isActiveDeck': false,
          },
          'scratchDeckA': <String, Object?>{
            'processorPresent': true,
            'timestampMatches': 500,
            'timestampMisses': 2,
            'renderedBlocks': 120,
            'activeRenderFallbacks': 3,
          },
          'scratchDeckB': <String, Object?>{
            'processorPresent': false,
          },
        },
      });

      expect(state.audioUnderrunCountA, 2);
      expect(state.audioUnderrunCountB, 1);
      expect(state.lastUnderrunDeck, 'B');
      expect(state.lastUnderrunBufferSizeFrames, 4096);
      expect(state.lastUnderrunBufferSizeMs, 84);
      expect(state.lastUnderrunElapsedSinceFeedMs, 126);
      expect(state.lastUnderrunElapsedRealtimeMs, 987654);
      expect(state.lastUnderrunContext['mediaId'], 'track-b');
      expect(state.lastUnderrunContext['positionMs'], 43210);
      expect(state.lastUnderrunContext['routeDeviceId'], 7);
      expect(state.lastUnderrunContext['isActiveDeck'], isFalse);
      expect(state.scratchDiagnosticsA['processorPresent'], isTrue);
      expect(state.scratchDiagnosticsA['timestampMatches'], 500);
      expect(state.scratchDiagnosticsA['activeRenderFallbacks'], 3);
      expect(state.scratchDiagnosticsB['processorPresent'], isFalse);
    });

    test('parses native standby invalidation reason and incoming identity', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'mediaId': 'outgoing-track',
        'incomingMediaId': 'incoming-track',
        'lastPreloadInvalidationReason': 'queue_sync_prepared_occurrence_changed',
        'lastPreloadInvalidationElapsedRealtimeMs': 987650,
        'preloadInvalidationCount': 4,
        'crossfadeStatus': 'fading',
        'crossfadeProgress': 0.35,
      });

      expect(state.incomingMediaId, 'incoming-track');
      expect(state.lastPreloadInvalidationReason,
          'queue_sync_prepared_occurrence_changed');
      expect(state.lastPreloadInvalidationElapsedRealtimeMs, 987650);
      expect(state.preloadInvalidationCount, 4);
      expect(state.crossfadeStatus, 'fading');
      expect(state.crossfadeProgress, 0.35);
    });

    test('parses native MediaItem transition identity and reason', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'mediaId': 'track-b',
        'lastMediaTransitionDeckId': 'B',
        'lastMediaTransitionMediaId': 'track-b',
        'lastMediaTransitionReason': 0,
        'lastMediaTransitionReasonName': 'repeat',
        'lastMediaTransitionElapsedRealtimeMs': 987700,
        'repeatMode': 'off',
        'crossfadeStatus': 'completed',
      });

      expect(state.lastMediaTransitionDeckId, 'B');
      expect(state.lastMediaTransitionMediaId, 'track-b');
      expect(state.lastMediaTransitionReason, 0);
      expect(state.lastMediaTransitionReasonName, 'repeat');
      expect(state.lastMediaTransitionElapsedRealtimeMs, 987700);
    });

    test('parses buffering, completion, and buffered position independently', () {
      final buffering = Media3PlaybackState.fromMap(<Object?, Object?>{
        'playbackState': 2,
        'isBuffering': true,
        'isCompleted': false,
        'positionMs': 1200,
        'bufferedPositionMs': 6400,
        'isPlaying': false,
      });

      expect(buffering.isBuffering, isTrue);
      expect(buffering.isCompleted, isFalse);
      expect(buffering.bufferedPosition, const Duration(milliseconds: 6400));

      final completed = Media3PlaybackState.fromMap(<Object?, Object?>{
        'playbackState': 4,
        'isBuffering': false,
        'isCompleted': true,
        'positionMs': 9000,
        'bufferedPositionMs': 9000,
      });
      expect(completed.isBuffering, isFalse);
      expect(completed.isCompleted, isTrue);
      expect(completed.bufferedPosition, const Duration(milliseconds: 9000));
    });

    test('clamps invalid negative time and out-of-range volume', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'positionMs': -50,
        'durationMs': -1,
        'volume': 4.0,
      });

      expect(state.position, Duration.zero);
      expect(state.duration, isNull);
      expect(state.volume, 1.0);
      expect(state.crossfadeStatus, 'idle');
      expect(state.crossfadeProgress, 0.0);
      expect(state.activeDeckVolume, 1.0);
      expect(state.standbyDeckVolume, 0.0);
    });

    test('uses safe defaults for non-finite native numeric fields', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'positionMs': double.infinity,
        'durationMs': double.infinity,
        'playbackState': double.nan,
        'currentMediaItemIndex': double.infinity,
        'mediaItemCount': double.nan,
        'audioSessionId': double.infinity,
      });

      expect(state.position, Duration.zero);
      expect(state.duration, isNull);
      expect(state.playbackState, 0);
      expect(state.currentMediaItemIndex, -1);
      expect(state.mediaItemCount, 0);
      expect(state.audioSessionId, isNull);
    });

    test('uses safe defaults for malformed snapshot values', () {
      final state = Media3PlaybackState.fromMap(<Object?, Object?>{
        'positionMs': 'unknown',
        'volume': double.nan,
        'isPlaying': 'yes',
      });

      expect(state.position, Duration.zero);
      expect(state.volume, 1.0);
      expect(state.isPlaying, isFalse);
      expect(state.mediaId, isNull);
      expect(state.audioSessionId, isNull);
      expect(state.repeatMode, 'off');
      expect(state.shuffleModeEnabled, isFalse);
    });
  });
  group('Media3PhysicalGainDiagnostics', () {
    Media3PlaybackState state({
      required String activeDeckId,
      required String crossfadeStatus,
      double activeGain = 1,
      double standbyGain = 0,
      double deckAGain = 0.2,
      double deckBGain = 0.8,
      int deckASession = 41,
      int deckBSession = 42,
    }) => Media3PlaybackState.fromMap(<Object?, Object?>{
      'activeDeckId': activeDeckId,
      'crossfadeStatus': crossfadeStatus,
      'crossfadeProgress': 1.0,
      'activeDeckVolume': activeGain,
      'standbyDeckVolume': standbyGain,
      'deckA': <Object?, Object?>{
        'audioSessionId': deckASession,
        'volume': deckAGain,
        'mediaId': 'track-a',
      },
      'deckB': <Object?, Object?>{
        'audioSessionId': deckBSession,
        'volume': deckBGain,
        'mediaId': 'track-b',
      },
    });

    test('ignores logical active/standby role swap when physical gains are stable', () {
      final before = state(
        activeDeckId: 'A',
        crossfadeStatus: 'fading',
        activeGain: 0.0,
        standbyGain: 1.0,
        deckAGain: 0.0,
        deckBGain: 1.0,
      );
      final after = state(
        activeDeckId: 'B',
        crossfadeStatus: 'completed',
        activeGain: 1.0,
        standbyGain: 0.0,
        deckAGain: 0.0,
        deckBGain: 1.0,
      );
      expect(Media3PhysicalGainDiagnostics.detect(before, after), isNull);
    });

    test('reports a real gain jump on the same physical AudioTrack session', () {
      final before = state(
        activeDeckId: 'A',
        crossfadeStatus: 'fading',
        deckAGain: 0.1,
        deckBGain: 0.8,
      );
      final after = state(
        activeDeckId: 'B',
        crossfadeStatus: 'completed',
        deckAGain: 0.9,
        deckBGain: 0.8,
      );
      final diagnostic = Media3PhysicalGainDiagnostics.detect(before, after);
      expect(diagnostic, isNotNull);
      final changes = diagnostic!['physicalDeckChanges'] as Map;
      expect(changes.keys, contains('A'));
      expect(changes.keys, isNot(contains('B')));
      expect((changes['A'] as Map)['gainDelta'], closeTo(0.8, 0.0001));
      expect(diagnostic['activeRoleChanged'], isTrue);
    });

    test('does not compare physical decks across AudioTrack session replacement', () {
      final before = state(
        activeDeckId: 'A',
        crossfadeStatus: 'fading',
        deckAGain: 0.1,
        deckASession: 41,
      );
      final after = state(
        activeDeckId: 'A',
        crossfadeStatus: 'completed',
        deckAGain: 0.9,
        deckASession: 99,
      );
      expect(Media3PhysicalGainDiagnostics.detect(before, after), isNull);
    });

    test('does not flag large changes outside a crossfade transition', () {
      final before = state(
        activeDeckId: 'A',
        crossfadeStatus: 'idle',
        deckAGain: 0.1,
      );
      final after = state(
        activeDeckId: 'A',
        crossfadeStatus: 'idle',
        deckAGain: 0.9,
      );
      expect(Media3PhysicalGainDiagnostics.detect(before, after), isNull);
    });
  });

  group('Media3PlaybackClient native acknowledgements', () {
    const channel = MethodChannel('resonate/media3_test_ack');
    late Media3PlaybackClient client;

    setUp(() {
      client = Media3PlaybackClient(methodChannel: channel);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    test('sends a validated playback pitch to native Media3', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });

      await client.setPlaybackPitch(0.9);
      expect(captured?.method, 'setPlaybackPitch');
      expect((captured?.arguments as Map)['pitch'], 0.9);
      await expectLater(client.setPlaybackPitch(2.1), throwsArgumentError);
      await expectLater(client.setPlaybackPitch(double.nan), throwsArgumentError);
    });

    test('sends independent deck speed and pitch atomically to native Media3', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });
      await client.setDeckPlaybackParameters(
        activeSpeed: 1.04, activePitch: 1.0,
        standbySpeed: 0.97, standbyPitch: 0.97,
      );
      expect(captured?.method, 'setDeckPlaybackParameters');
      expect(captured?.arguments, {
        'activeSpeed': 1.04, 'activePitch': 1.0,
        'standbySpeed': 0.97, 'standbyPitch': 0.97,
      });
      await expectLater(
        client.setDeckPlaybackParameters(
          activeSpeed: 1.04, activePitch: 2.1,
          standbySpeed: 1.0, standbyPitch: 1.0,
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.setDeckPlaybackParameters(
          activeSpeed: double.nan, activePitch: 1.0,
          standbySpeed: 1.0, standbyPitch: 1.0,
        ),
        throwsArgumentError,
      );
    });

    test('sends validated independent deck speeds to native Media3', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });

      await client.setDeckPlaybackSpeeds(activeSpeed: 1.12, standbySpeed: 0.93);
      expect(captured?.method, 'setDeckPlaybackSpeeds');
      expect(captured?.arguments, {
        'activeSpeed': 1.12,
        'standbySpeed': 0.93,
      });
      await expectLater(
        client.setDeckPlaybackSpeeds(activeSpeed: 2.1, standbySpeed: 1.0),
        throwsArgumentError,
      );
      await expectLater(
        client.setDeckPlaybackSpeeds(activeSpeed: 1.0, standbySpeed: double.nan),
        throwsArgumentError,
      );
    });

    test('sends a verified transition SFX cue with its timing and fade envelope', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });
      final sfxUri = Uri.parse('asset:///flutter_assets/assets/sfx/catalog/whooshes/whoosh-001.wav');
      await client.previewTransition(
        outgoingUri: Uri.file('/music/out.mp3'),
        incomingUri: Uri.file('/music/in.mp3'),
        outgoingStart: const Duration(seconds: 40),
        incomingStart: const Duration(seconds: 12),
        duration: const Duration(seconds: 6),
        strategy: 'safeCrossfade',
        mode: 'transition',
        sfxUri: sfxUri,
        sfxDuration: const Duration(milliseconds: 1400),
        sfxTriggerOffset: const Duration(milliseconds: 1800),
        sfxGain: 0.07,
        sfxFadeIn: const Duration(milliseconds: 80),
        sfxFadeOut: const Duration(milliseconds: 300),
      );
      expect(captured?.method, 'previewTransition');
      expect(captured?.arguments, {
        'sessionId': 1,
        'outgoingUri': Uri.file('/music/out.mp3').toString(),
        'incomingUri': Uri.file('/music/in.mp3').toString(),
        'outgoingStartMs': 40000,
        'incomingStartMs': 12000,
        'durationMs': 6000,
        'strategy': 'safeCrossfade',
        'mode': 'transition',
        'sfxUri': sfxUri.toString(),
        'sfxDurationMs': 1400,
        'sfxTriggerOffsetMs': 1800,
        'sfxGain': 0.07,
        'sfxFadeInMs': 80,
        'sfxFadeOutMs': 300,
      });
    });

    test('rejects invalid transition SFX timing and gain before native dispatch', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => true);
      final args = {
        'outgoingUri': Uri.file('/music/out.mp3'),
        'incomingUri': Uri.file('/music/in.mp3'),
        'outgoingStart': const Duration(seconds: 40),
        'incomingStart': const Duration(seconds: 12),
        'duration': const Duration(seconds: 6),
        'strategy': 'safeCrossfade',
        'mode': 'transition',
        'sfxUri': Uri.parse('asset:///flutter_assets/assets/sfx/catalog/whooshes/whoosh-001.wav'),
        'sfxDuration': const Duration(milliseconds: 1000),
      };
      await expectLater(
        client.previewTransition(
          outgoingUri: args['outgoingUri'] as Uri,
          incomingUri: args['incomingUri'] as Uri,
          outgoingStart: args['outgoingStart'] as Duration,
          incomingStart: args['incomingStart'] as Duration,
          duration: args['duration'] as Duration,
          strategy: args['strategy'] as String,
          mode: args['mode'] as String,
          sfxUri: args['sfxUri'] as Uri,
          sfxDuration: args['sfxDuration'] as Duration,
          sfxTriggerOffset: const Duration(seconds: 6),
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.previewTransition(
          outgoingUri: args['outgoingUri'] as Uri,
          incomingUri: args['incomingUri'] as Uri,
          outgoingStart: args['outgoingStart'] as Duration,
          incomingStart: args['incomingStart'] as Duration,
          duration: args['duration'] as Duration,
          strategy: args['strategy'] as String,
          mode: args['mode'] as String,
          sfxUri: args['sfxUri'] as Uri,
          sfxDuration: args['sfxDuration'] as Duration,
          sfxGain: 1.1,
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.previewTransition(
          outgoingUri: args['outgoingUri'] as Uri,
          incomingUri: args['incomingUri'] as Uri,
          outgoingStart: args['outgoingStart'] as Duration,
          incomingStart: args['incomingStart'] as Duration,
          duration: args['duration'] as Duration,
          strategy: args['strategy'] as String,
          mode: args['mode'] as String,
          sfxUri: args['sfxUri'] as Uri,
          sfxDuration: args['sfxDuration'] as Duration,
          sfxFadeIn: const Duration(milliseconds: 600),
          sfxFadeOut: const Duration(milliseconds: 500),
        ),
        throwsArgumentError,
      );
    });

    test('sends validated auxiliary sample playback and gain commands', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });

      final uri = Uri.parse('asset:///flutter_assets/assets/sfx/whoosh.wav');
      await client.playAuxiliarySound(uri, volume: 0.12, startPosition: const Duration(milliseconds: 120), endPosition: const Duration(milliseconds: 780));
      await client.setAuxiliarySoundVolume(0.04);
      await client.stopAuxiliarySound();

      expect(calls.map((call) => call.method), [
        'playAuxiliarySound',
        'setAuxiliarySoundVolume',
        'stopAuxiliarySound',
      ]);
      expect(calls.first.arguments, {
        'uri': uri.toString(),
        'volume': 0.12,
        'startPositionMs': 120,
        'endPositionMs': 780,
      });
      expect(calls[1].arguments, {'volume': 0.04});

      await expectLater(
        client.playAuxiliarySound(Uri.parse('javascript:alert(1)'), volume: 0.1),
        throwsArgumentError,
      );
      await expectLater(
        client.playAuxiliarySound(uri, volume: 1.1),
        throwsArgumentError,
      );
      await expectLater(
        client.playAuxiliarySound(uri, volume: 0.1, startPosition: const Duration(seconds: 2), endPosition: const Duration(seconds: 1)),
        throwsArgumentError,
      );
      await expectLater(
        client.setAuxiliarySoundVolume(double.nan),
        throwsArgumentError,
      );
    });

    test('sends and clears a validated deck EQ overlay', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });

      await client.setDeckEqOverlay(
        deck: 'standby',
        centersHz: <double>[80, 1000, 12000],
        gainsDb: <double>[-6, 0, 6],
      );
      expect(captured?.method, 'setDeckEqOverlay');
      expect(captured?.arguments, {
        'deck': 'standby',
        'centersHz': <double>[80, 1000, 12000],
        'gainsDb': <double>[-6, 0, 6],
      });

      await client.clearDeckEqOverlay(deck: 'active');
      expect(captured?.method, 'clearDeckEqOverlay');
      expect(captured?.arguments, {'deck': 'active'});

      await expectLater(
        client.setDeckEqOverlay(
          deck: 'both',
          centersHz: <double>[100],
          gainsDb: <double>[1],
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.setDeckEqOverlay(
          deck: 'active',
          centersHz: <double>[100, 200],
          gainsDb: <double>[1],
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.setDeckEqOverlay(
          deck: 'active',
          centersHz: <double>[100],
          gainsDb: <double>[double.nan],
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.setDeckEqOverlay(
          deck: 'active',
          centersHz: <double>[1000, 100],
          gainsDb: <double>[1, 0],
        ),
        throwsArgumentError,
      );
    });

    test('sends a validated playback speed to native Media3', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });

      await client.setPlaybackSpeed(1.15);
      expect(captured?.method, 'setPlaybackSpeed');
      expect((captured?.arguments as Map)['speed'], 1.15);
      await expectLater(client.setPlaybackSpeed(2.1), throwsArgumentError);
      await expectLater(client.setPlaybackSpeed(double.nan), throwsArgumentError);
    });

    test('rejects a queue command explicitly refused by native Media3', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => false);

      await expectLater(
        client.setQueue(
          <Media3QueueItem>[
            Media3QueueItem(
              id: 'track-1',
              uri: Uri.file('/music/one.mp3'),
              title: 'One',
            ),
          ],
        ),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'MEDIA3_COMMAND_REJECTED',
          ),
        ),
      );
    });

    test('sends live queue reconciliation as a single native command', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });

      await client.synchronizeQueue(<Media3QueueItem>[
        Media3QueueItem(
          id: 'track-1',
          uri: Uri.file('/music/one.mp3'),
          title: 'One',
        ),
        Media3QueueItem(
          id: 'track-2',
          uri: Uri.file('/music/two.mp3'),
          title: 'Two',
        ),
      ]);

      expect(captured?.method, 'synchronizeQueue');
      final arguments = Map<Object?, Object?>.from(captured!.arguments as Map);
      final items = arguments['items'] as List<Object?>;
      expect(items, hasLength(2));
      expect((items.first as Map<Object?, Object?>)['id'], 'track-1');
    });

    test('forwards large live queues without an arbitrary client limit', () async {
      List<Object?>? forwarded;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        forwarded = (call.arguments as Map)['items'] as List<Object?>;
        return true;
      });
      final items = List<Media3QueueItem>.generate(
        501,
        (index) => Media3QueueItem(
          id: 'track-$index',
          uri: Uri.file('/music/$index.mp3'),
          title: 'Track $index',
        ),
      );

      await client.synchronizeQueue(items);
      expect(forwarded, hasLength(501));
      expect((forwarded!.last as Map<Object?, Object?>)['id'], 'track-500');
    });

    test('forwards large initial and preload queues without arbitrary limits', () async {
      List<Object?>? forwarded;
      String? forwardedMethod;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        forwardedMethod = call.method;
        forwarded = (call.arguments as Map)['items'] as List<Object?>;
        return true;
      });
      final items = List<Media3QueueItem>.generate(
        501,
        (index) => Media3QueueItem(
          id: 'track-$index',
          uri: Uri.file('/music/$index.mp3'),
          title: 'Track $index',
        ),
      );

      await client.setQueue(items, startIndex: 500);
      expect(forwardedMethod, 'setQueue');
      expect(forwarded, hasLength(501));
      expect((forwarded!.last as Map<Object?, Object?>)['id'], 'track-500');

      await client.preloadNext(items.last, queue: items, startIndex: 500);
      expect(forwardedMethod, 'preloadNext');
      expect(forwarded, hasLength(501));
      expect((forwarded!.last as Map<Object?, Object?>)['id'], 'track-500');
    });

    test('forwards DJ phrase-alignment position to the native preload deck', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });

      final item = Media3QueueItem(
        id: 'incoming',
        uri: Uri.file('/music/incoming.mp3'),
        title: 'Incoming',
      );
      await client.preloadNext(
        item,
        startPosition: const Duration(milliseconds: 18450),
      );

      expect(captured?.method, 'preloadNext');
      final arguments = Map<Object?, Object?>.from(captured!.arguments as Map);
      expect(arguments['positionMs'], 18450);

      await expectLater(
        client.preloadNext(item, startPosition: const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
    });

    test('forwards guarded standby cue identity and position', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });

      await client.seekStandby(
        position: const Duration(milliseconds: 12345),
        expectedMediaId: 'incoming-occurrence-7',
        expectedQueueIndex: 7,
      );

      expect(captured?.method, 'seekStandby');
      final arguments = Map<Object?, Object?>.from(captured!.arguments as Map);
      expect(arguments['positionMs'], 12345);
      expect(arguments['expectedMediaId'], 'incoming-occurrence-7');
      expect(arguments['expectedQueueIndex'], 7);

      await expectLater(
        client.seekStandby(
          position: const Duration(milliseconds: -1),
          expectedMediaId: 'incoming-occurrence-7',
          expectedQueueIndex: 7,
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.seekStandby(
          position: Duration.zero,
          expectedMediaId: ' ',
          expectedQueueIndex: 7,
        ),
        throwsArgumentError,
      );
    });

    test('rejects a volume command when native gain policy declines it', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => false);

      await expectLater(
        client.setVolume(0.5),
        throwsA(isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'MEDIA3_COMMAND_REJECTED',
        )),
      );
    });

    test('does not report crossfade cancellation success when service refuses', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => false);

      await expectLater(
        client.cancelCrossfade(),
        throwsA(isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'MEDIA3_COMMAND_REJECTED',
        )),
      );
    });
  });

  group('Media3PlaybackClient input validation', () {
    final client = Media3PlaybackClient();

    test('rejects source URIs without a scheme before channel invocation', () async {
      await expectLater(
        client.setSource(Uri.parse('/storage/emulated/0/Music/song.mp3')),
        throwsArgumentError,
      );
    });

    test('rejects negative seek positions before channel invocation', () async {
      await expectLater(
        client.seekTo(const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
    });

    test('rejects non-finite volume before channel invocation', () async {
      await expectLater(client.setVolume(double.nan), throwsArgumentError);
    });

    test('rejects invalid gain factors before channel invocation', () async {
      await expectLater(
        client.setGainFactors(trackLevel: double.nan),
        throwsArgumentError,
      );
      await expectLater(
        client.setGainFactors(preamp: -0.01),
        throwsArgumentError,
      );
      await expectLater(
        client.setGainFactors(preamp: 4.01),
        throwsArgumentError,
      );
      await expectLater(
        client.setGainFactors(focusDuck: 1.01),
        throwsArgumentError,
      );
    });

    test('accepts positive preamp boost up to 4x without requiring native playback', () async {
      await expectLater(
        client.setGainFactors(trackLevel: 0.25, preamp: 2.0),
        throwsA(isA<MissingPluginException>()),
      );
    });

    test('validates shuffle mode and reaches the platform channel', () async {
      await expectLater(
        client.setShuffleMode(true),
        throwsA(isA<MissingPluginException>()),
      );
    });

    test('accepts normalized gain factors without requiring native playback', () async {
      // Validation completes before the platform call; a missing platform
      // implementation is expected only after valid values are accepted.
      await expectLater(
        client.setGainFactors(
          trackLevel: 0.8,
          preamp: 0.7,
          sleepFade: 0.5,
          focusDuck: 1.0,
        ),
        throwsA(isA<MissingPluginException>()),
      );
    });

    test('rejects an empty native queue before channel invocation', () async {
      await expectLater(client.setQueue(const <Media3QueueItem>[]), throwsArgumentError);
    });

    test('rejects an out-of-range queue index before channel invocation', () async {
      await expectLater(
        client.setQueue(
          <Media3QueueItem>[
            Media3QueueItem(
              id: 'track-1',
              uri: Uri(scheme: 'file', path: '/music/one.mp3'),
              title: 'One',
            ),
          ],
          startIndex: 1,
        ),
        throwsArgumentError,
      );
    });

    test('rejects repeat modes not supported by Media3 queue policy', () async {
      await expectLater(client.setRepeatMode('random'), throwsArgumentError);
    });

    test('queue item requires a URI scheme', () {
      final item = Media3QueueItem(
        id: 'track-1',
        uri: Uri(path: '/music/one.mp3'),
        title: 'One',
      );
      expect(item.toMap, throwsArgumentError);
    });
  });

  group('Media3 persistent DJ deck commands', () {
    const channel = MethodChannel('resonate/media3_test_dj_decks');
    late Media3PlaybackClient client;

    setUp(() {
      client = Media3PlaybackClient(methodChannel: channel);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    test('sends isolated deck queue, transport, cue, tempo and mixer commands', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      final item = Media3QueueItem(
        id: 'dj-track-a',
        uri: Uri.file('/music/dj-track-a.flac'),
        title: 'DJ Track A',
        artist: 'Artist',
      );

      await client.enableDjDualDeckMode();
      await client.loadDjDeck('A', <Media3QueueItem>[item]);
      await client.playDjDeck('A');
      await client.pauseDjDeck('B');
      await client.seekDjDeck(
        deckId: 'A',
        position: const Duration(seconds: 42),
        expectedMediaId: 'dj-track-a',
      );
      await client.setDjDeckPlaybackParameters(
        deckId: 'B',
        speed: 1.04,
        pitch: 1.0,
      );
      await client.setDjCrossfader(0.35);
      await client.setDjDeckChannelGain(deckId: 'A', gain: 0.82);
      await client.clearDjDeck('B');
      await client.disableDjDualDeckMode();

      expect(calls.map((call) => call.method).toList(), [
        'enableDjDualDeckMode',
        'loadDjDeck',
        'playDjDeck',
        'pauseDjDeck',
        'seekDjDeck',
        'setDjDeckPlaybackParameters',
        'setDjCrossfader',
        'setDjDeckChannelGain',
        'clearDjDeck',
        'disableDjDualDeckMode',
      ]);
      final loadArgs = Map<Object?, Object?>.from(calls[1].arguments as Map);
      expect(loadArgs['deckId'], 'A');
      expect(loadArgs['startIndex'], 0);
      expect((loadArgs['items'] as List).single['id'], 'dj-track-a');
      final seekArgs = Map<Object?, Object?>.from(calls[4].arguments as Map);
      expect(seekArgs['positionMs'], 42000);
      expect(seekArgs['expectedMediaId'], 'dj-track-a');
      final tempoArgs = Map<Object?, Object?>.from(calls[5].arguments as Map);
      expect(tempoArgs['deckId'], 'B');
      expect(tempoArgs['speed'], 1.04);
      expect(tempoArgs['pitch'], 1.0);
      final faderArgs = Map<Object?, Object?>.from(calls[6].arguments as Map);
      expect(faderArgs['position'], 0.35);
      final gainArgs = Map<Object?, Object?>.from(calls[7].arguments as Map);
      expect(gainArgs['deckId'], 'A');
      expect(gainArgs['gain'], 0.82);
    });

    test('sends and clears native A/B loop ranges with track identity', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });

      await client.setDjDeckLoopRange(
        deckId: 'B',
        start: const Duration(seconds: 12),
        end: const Duration(seconds: 16),
        expectedMediaId: 'track-b',
      );
      await client.clearDjDeckLoop(deckId: 'B');

      expect(calls.map((call) => call.method), [
        'setDjDeckLoopRange',
        'clearDjDeckLoop',
      ]);
      final args = Map<Object?, Object?>.from(calls.first.arguments as Map);
      expect(args['deckId'], 'B');
      expect(args['startMs'], 12000);
      expect(args['endMs'], 16000);
      expect(args['expectedMediaId'], 'track-b');
    });

    test('sends scratch release capture, asynchronous transfer and cursor handoff', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'beginDjScratchReleaseCapture':
            return true;
          case 'transferDjScratchReleaseTail':
            return 'READY_FOR_RELEASE';
          case 'isDjScratchReleaseDrained':
            return true;
          case 'requestDjScratchRelease':
            return 'WAITING_FOR_PCM_ALIGNMENT';
          default:
            return false;
        }
      });

      await client.beginDjScratchReleaseCapture(
        deckId: 'A',
        expectedMediaId: 'scratch-track-a',
      );
      await client.transferDjScratchReleaseTail(
        deckId: 'A',
        expectedMediaId: 'scratch-track-a',
      );
      await client.requestDjScratchRelease(
        deckId: 'A',
        expectedMediaId: 'scratch-track-a',
        cursor: const Duration(milliseconds: 18425),
      );

      expect(calls.map((call) => call.method), [
        'beginDjScratchReleaseCapture',
        'transferDjScratchReleaseTail',
        'isDjScratchReleaseDrained',
        'requestDjScratchRelease',
      ]);
      final beginArgs = Map<Object?, Object?>.from(calls[0].arguments as Map);
      expect(beginArgs['deckId'], 'A');
      expect(beginArgs['expectedMediaId'], 'scratch-track-a');
      final transferArgs = Map<Object?, Object?>.from(calls[1].arguments as Map);
      expect(transferArgs['deckId'], 'A');
      expect(transferArgs['expectedMediaId'], 'scratch-track-a');
      final releaseArgs = Map<Object?, Object?>.from(calls[3].arguments as Map);
      expect(releaseArgs['cursorMediaTimeUs'], 18425000);
      expect(releaseArgs['expectedMediaId'], 'scratch-track-a');
    });

    test('validates scratch release media identity and cursor before native calls', () async {
      await expectLater(
        client.beginDjScratchReleaseCapture(
          deckId: 'A',
          expectedMediaId: ' ',
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.requestDjScratchRelease(
          deckId: 'B',
          expectedMediaId: 'track-b',
          cursor: const Duration(milliseconds: -1),
        ),
        throwsArgumentError,
      );
    });

    test('rejects a failed native scratch release transfer result', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => 'ABORTED');
      await expectLater(
        client.transferDjScratchReleaseTail(
          deckId: 'B',
          expectedMediaId: 'scratch-track-b',
        ),
        throwsA(isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'DJ_SCRATCH_RELEASE_FAILED',
        )),
      );
    });

    test('rejects invalid deck identities, queue indices and mixer values', () async {
      await expectLater(client.playDjDeck('C'), throwsArgumentError);
      await expectLater(client.clearDjDeck(''), throwsArgumentError);
      await expectLater(
        client.loadDjDeck('A', const <Media3QueueItem>[]),
        throwsArgumentError,
      );
      await expectLater(
        client.loadDjDeck(
          'B',
          <Media3QueueItem>[
            Media3QueueItem(
              id: 'one',
              uri: Uri.file('/music/one.mp3'),
              title: 'One',
            ),
          ],
          startIndex: 1,
        ),
        throwsArgumentError,
      );
      await expectLater(client.setDjCrossfader(double.nan), throwsArgumentError);
      await expectLater(client.setDjCrossfader(1.01), throwsArgumentError);
      await expectLater(
        client.setDjDeckChannelGain(deckId: 'A', gain: double.nan),
        throwsArgumentError,
      );
      await expectLater(
        client.setDjDeckChannelGain(deckId: 'C', gain: 0.8),
        throwsArgumentError,
      );
      await expectLater(
        client.setDjDeckChannelGain(deckId: 'B', gain: 1.01),
        throwsArgumentError,
      );
      await expectLater(
        client.setDjDeckPlaybackParameters(
          deckId: 'A',
          speed: 2.01,
          pitch: 1.0,
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.seekDjDeck(
          deckId: 'B',
          position: const Duration(milliseconds: -1),
          expectedMediaId: 'track-b',
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.setDjDeckLoopRange(
          deckId: 'A',
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 2),
          expectedMediaId: 'track-a',
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.setDjDeckLoopRange(
          deckId: 'C',
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 4),
          expectedMediaId: 'track-a',
        ),
        throwsArgumentError,
      );
    });
  });

  group('Media3 isolated transition audition', () {
    const channel = MethodChannel('resonate/media3_test_audition');
    late Media3PlaybackClient client;
    setUp(() { client = Media3PlaybackClient(methodChannel: channel); });
    tearDown(() { TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null); });
    test('sends both cues and a bounded blend duration', () async {
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async { captured = call; return true; });
      final outUri = Uri.file('/music/outgoing.flac');
      final inUri = Uri.file('/music/incoming.flac');
      await client.previewTransition(
        outgoingUri: outUri, incomingUri: inUri,
        outgoingStart: const Duration(seconds: 92),
        incomingStart: const Duration(seconds: 14),
        duration: const Duration(milliseconds: 6500),
        strategy: 'breakdownDrop', mode: 'transition',
      );
      expect(captured?.method, 'previewTransition');
      expect(captured?.arguments, {
        'sessionId': 1,
        'outgoingUri': outUri.toString(), 'incomingUri': inUri.toString(),
        'outgoingStartMs': 92000, 'incomingStartMs': 14000, 'durationMs': 6500,
        'strategy': 'breakdownDrop', 'mode': 'transition',
      });
      await client.stopTransitionPreview();
      expect(captured?.method, 'stopTransitionPreview');
    });
    test('sends isolated preview pause resume and seek commands', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          calls.add(call);
          return true;
        },
      );
      final uri = Uri.file('/music/preview.mp3');
      await client.previewTransition(
        outgoingUri: uri,
        incomingUri: uri,
        outgoingStart: Duration.zero,
        incomingStart: Duration.zero,
        duration: const Duration(seconds: 5),
        strategy: 'safeCrossfade',
        mode: 'transition',
      );
      await client.pauseTransitionPreview();
      await client.resumeTransitionPreview();
      await client.seekTransitionPreview(const Duration(milliseconds: 2750));
      expect(calls.map((call) => call.method), [
        'previewTransition',
        'pauseTransitionPreview',
        'resumeTransitionPreview',
        'seekTransitionPreview',
      ]);
      expect(calls.map((call) => call.arguments), [
        {
          'sessionId': 1,
          'outgoingUri': uri.toString(),
          'incomingUri': uri.toString(),
          'outgoingStartMs': 0,
          'incomingStartMs': 0,
          'durationMs': 5000,
          'strategy': 'safeCrossfade',
          'mode': 'transition',
        },
        {'sessionId': 1},
        {'sessionId': 1},
        {'sessionId': 1, 'positionMs': 2750},
      ]);
    });

    test('rejects negative isolated preview seek before platform dispatch', () async {
      await expectLater(
        client.seekTransitionPreview(const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
    });

    test('rejects unknown strategies before invoking the platform channel', () async {
      final uri = Uri.file('/music/track.flac');
      await expectLater(client.previewTransition(
        outgoingUri: uri, incomingUri: uri,
        outgoingStart: Duration.zero, incomingStart: Duration.zero,
        duration: const Duration(seconds: 5),
        strategy: 'madeUpTransition', mode: 'transition',
      ), throwsArgumentError);
    });
    test('rejects unsupported preview modes', () async {
      final uri = Uri.file('/music/track.flac');
      await expectLater(client.previewTransition(
        outgoingUri: uri, incomingUri: uri,
        outgoingStart: Duration.zero, incomingStart: Duration.zero,
        duration: const Duration(seconds: 5), strategy: 'safeCrossfade', mode: 'both',
      ), throwsArgumentError);
    });
    test('rejects unsupported URIs, negative cues and short blends', () async {
      final uri = Uri.file('/music/track.flac');
      await expectLater(client.previewTransition(
        outgoingUri: Uri.parse('javascript:alert(1)'), incomingUri: uri,
        outgoingStart: Duration.zero, incomingStart: Duration.zero,
        duration: const Duration(seconds: 5),
        strategy: 'safeCrossfade', mode: 'transition',
      ), throwsArgumentError);
      await expectLater(client.previewTransition(
        outgoingUri: uri, incomingUri: uri,
        outgoingStart: const Duration(milliseconds: -1), incomingStart: Duration.zero,
        duration: const Duration(seconds: 5),
        strategy: 'safeCrossfade', mode: 'transition',
      ), throwsArgumentError);
      await expectLater(client.previewTransition(
        outgoingUri: uri, incomingUri: uri,
        outgoingStart: Duration.zero, incomingStart: Duration.zero,
        duration: const Duration(seconds: 1),
        strategy: 'safeCrossfade', mode: 'transition',
      ), throwsArgumentError);
    });
  });

}
