import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/media3_music_provider_adapter.dart';
import 'package:resonate/services/media3_playback_client.dart';
import 'package:resonate/services/playback_backend.dart';

Song song({
  String id = 'track-1',
  String filePath = '/storage/emulated/0/Music/one song.mp3',
  String? albumArt,
}) =>
    Song(
      id: id,
      title: 'One',
      artist: 'Resonate Artist',
      album: 'Resonate Album',
      filePath: filePath,
      duration: const Duration(minutes: 3),
      dateAdded: DateTime.utc(2026, 1, 1),
      albumArt: albumArt,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Media3QueueItem.fromSong', () {
    test('maps song metadata and absolute paths to file URIs', () {
      final item = Media3QueueItem.fromSong(song());

      expect(item.id, 'track-1');
      expect(item.title, 'One');
      expect(item.artist, 'Resonate Artist');
      expect(item.album, 'Resonate Album');
      expect(item.uri.scheme, 'file');
      // Uri.path is percent-encoded for spaces; toFilePath returns the
      // filesystem path that the native Media3 source should resolve.
      expect(item.uri.toFilePath(), '/storage/emulated/0/Music/one song.mp3');
    });

    test('preserves content URIs for Android MediaStore items', () {
      final item = Media3QueueItem.fromSong(
        song(filePath: 'content://media/external/audio/media/42'),
      );

      expect(item.uri.scheme, 'content');
      expect(item.uri.toString(), 'content://media/external/audio/media/42');
    });

    test('maps artwork paths and preserves artwork content URIs', () {
      final local = Media3QueueItem.fromSong(song(albumArt: '/storage/art/cover.jpg'));
      final content = Media3QueueItem.fromSong(song(
        albumArt: 'content://media/external/images/media/9',
      ));

      expect(local.artworkUri?.scheme, 'file');
      expect(content.artworkUri?.scheme, 'content');
    });

    test('rejects songs without a playable path', () {
      expect(
        () => Media3QueueItem.fromSong(song(filePath: '  ')),
        throwsArgumentError,
      );
    });
  });

  group('Media3MusicProviderAdapter', () {
    test('forwards an optional transition SFX cue through the Media3 client', () async {
      const channel = MethodChannel('resonate/media3_adapter_preview_test');
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        captured = call;
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      await adapter.playTransitionPreview(
        outgoingUri: Uri.file('/music/out.mp3'),
        incomingUri: Uri.file('/music/in.mp3'),
        outgoingStart: const Duration(seconds: 30),
        incomingStart: const Duration(seconds: 10),
        duration: const Duration(seconds: 6),
        strategy: 'safeCrossfade',
        mode: 'transition',
        sfxUri: Uri.parse('asset:///flutter_assets/assets/sfx/catalog/whooshes/sample.wav'),
        sfxDurationMs: 1200,
        sfxTriggerOffsetMs: 1500,
        sfxGain: 0.08,
        sfxFadeInMs: 80,
        sfxFadeOutMs: 300,
      );
      expect(captured?.method, 'previewTransition');
      expect((captured?.arguments as Map)['sfxDurationMs'], 1200);
      expect((captured?.arguments as Map)['sfxTriggerOffsetMs'], 1500);
      expect((captured?.arguments as Map)['sfxGain'], 0.08);
      expect((captured?.arguments as Map)['sfxFadeInMs'], 80);
      expect((captured?.arguments as Map)['sfxFadeOutMs'], 300);
    });

    test('rejects a queue containing no playable tracks', () async {
      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(),
      );
      await expectLater(
        adapter.loadQueue(<Song>[song(filePath: '  ')]),
        throwsArgumentError,
      );
    });

    test('rejects an index outside the playable queue', () async {
      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(),
      );
      await expectLater(
        adapter.loadQueue(<Song>[song()], startIndex: 1),
        throwsArgumentError,
      );
    });

    test('maps original queue indices around unplayable entries', () {
      final songs = <Song>[
        song(id: 'first'),
        song(id: 'unavailable', filePath: '  '),
        song(id: 'third', filePath: '/music/third.mp3'),
      ];

      expect(
        Media3MusicProviderAdapter.resolvePlayableStartIndex(songs, 2),
        1,
      );
      expect(
        Media3MusicProviderAdapter.resolveCurrentQueueIndex(
          songs,
          mediaId: 'third',
          playableIndex: 1,
        ),
        2,
      );
    });

    test('forwards scratch release lifecycle commands to native Media3', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/scratch-release-adapter');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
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
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      final releaseBackend = adapter as PlaybackDjScratchReleaseBackend;
      await releaseBackend.beginDjScratchReleaseCapture(
        deckId: 'B',
        expectedMediaId: 'track-b',
      );
      await releaseBackend.transferDjScratchReleaseTail(
        deckId: 'B',
        expectedMediaId: 'track-b',
      );
      await releaseBackend.requestDjScratchRelease(
        deckId: 'B',
        expectedMediaId: 'track-b',
        cursor: const Duration(milliseconds: 7200),
      );

      expect(calls.map((call) => call.method), [
        'beginDjScratchReleaseCapture',
        'transferDjScratchReleaseTail',
        'isDjScratchReleaseDrained',
        'requestDjScratchRelease',
      ]);
    });

    test('crossfade preload rejects an unplayable selected queue occurrence', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/preload-unplayable');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      final queue = <Song>[
        song(id: 'first'),
        song(id: 'missing', filePath: '  '),
        song(id: 'third', filePath: '/music/third.mp3'),
      ];

      await expectLater(
        adapter.preloadNext(queue[1], queue: queue, startIndex: 1),
        throwsArgumentError,
      );
      expect(calls, isEmpty);
    });

    test('crossfade preload maps selected occurrence after filtered entries', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/preload-index');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      final queue = <Song>[
        song(id: 'first'),
        song(id: 'missing', filePath: '  '),
        song(id: 'third', filePath: '/music/third.mp3'),
      ];
      await adapter.preloadNext(
        queue[2],
        queue: queue,
        startIndex: 2,
        startPosition: const Duration(milliseconds: 18450),
      );

      expect(calls, hasLength(1));
      expect(calls.single.method, 'preloadNext');
      final args = calls.single.arguments as Map<Object?, Object?>;
      expect(args['startIndex'], 1);
      expect(args['positionMs'], 18450);
      final items = args['items'] as List<Object?>;
      expect(items, hasLength(2));
      expect((items[1] as Map<Object?, Object?>)['id'], 'third');
    });

    test('does not guess duplicate queue occurrences when native ID conflicts', () {
      final repeated = song(id: 'duplicate');
      final songs = <Song>[
        repeated,
        song(id: 'middle', filePath: '/music/middle.mp3'),
        repeated,
      ];

      expect(
        Media3MusicProviderAdapter.resolveCurrentQueueIndex(
          songs,
          mediaId: 'missing',
          playableIndex: 0,
        ),
        isNull,
      );
    });

    test('native queue index disambiguates repeated media IDs', () {
      final repeated = song(id: 'duplicate');
      final songs = <Song>[
        repeated,
        song(id: 'middle', filePath: '/music/middle.mp3'),
        repeated,
      ];

      expect(
        Media3MusicProviderAdapter.resolveCurrentQueueIndex(
          songs,
          mediaId: 'duplicate',
          playableIndex: 2,
        ),
        2,
      );
      expect(
        Media3MusicProviderAdapter.resolveCurrentQueueIndex(
          songs,
          mediaId: 'duplicate',
          playableIndex: 0,
        ),
        0,
      );
    });

    test('does not guess when duplicate media ID conflicts with native index', () {
      final repeated = song(id: 'duplicate');
      final songs = <Song>[
        repeated,
        song(id: 'middle', filePath: '/music/middle.mp3'),
        repeated,
      ];

      // The native index identifies a different track, while the media ID
      // matches two queue occurrences. Neither signal is safe to prefer.
      expect(
        Media3MusicProviderAdapter.resolveCurrentQueueIndex(
          songs,
          mediaId: 'duplicate',
          playableIndex: 1,
        ),
        isNull,
      );
    });

    test('unique media ID recovers from a stale native queue index', () {
      final songs = <Song>[
        song(id: 'first'),
        song(id: 'second', filePath: '/music/second.mp3'),
        song(id: 'third', filePath: '/music/third.mp3'),
      ];

      expect(
        Media3MusicProviderAdapter.resolveCurrentQueueIndex(
          songs,
          mediaId: 'third',
          playableIndex: 0,
        ),
        2,
      );
    });

    test('forwards queue, transport policy, and gain updates to native Media3', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/media3');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      await adapter.loadQueue(<Song>[
        song(id: 'first'),
        song(id: 'unavailable', filePath: ' '),
        song(id: 'third', filePath: '/music/third.mp3'),
      ], startIndex: 2);
      await adapter.setRepeatMode(PlaybackQueueRepeatMode.all);
      await adapter.setShuffleMode(true);
      await adapter.setGainFactors(
        trackLevel: 0.8,
        preamp: 1.2,
        sleepFade: 0.9,
        focusDuck: 0.5,
      );
      await adapter.setDeckPlaybackSpeeds(activeSpeed: 1.06, standbySpeed: 0.96);
      await adapter.seek(const Duration(seconds: 17));
      await adapter.next();

      expect(calls.map((call) => call.method), [
        'setQueue',
        'setRepeatMode',
        'setShuffleMode',
        'setGainFactors',
        'setDeckPlaybackSpeeds',
        'seekTo',
        'skipToNext',
      ]);
      final queueArgs = calls.first.arguments as Map<Object?, Object?>;
      final items = queueArgs['items'] as List<Object?>;
      expect(queueArgs['startIndex'], 1);
      expect(items, hasLength(2));
      expect((items[1] as Map<Object?, Object?>)['id'], 'third');
      expect(calls[1].arguments, {'mode': 'all'});
      expect(calls[2].arguments, {'enabled': true});
      expect(calls[3].arguments, {
        'trackLevel': 0.8,
        'preamp': 1.2,
        'sleepFade': 0.9,
        'focusDuck': 0.5,
      });
      expect(calls[4].arguments, {
        'activeSpeed': 1.06,
        'standbySpeed': 0.96,
      });
      expect(calls[5].arguments, {'positionMs': 17000});
    });

    test('forwards explicit audio-focus ownership policy to native Media3', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/audio-focus-policy');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      await adapter.setAudioFocusHandling(false);

      expect(calls.map((call) => call.method), ['setAudioFocusHandling']);
      expect(calls.single.arguments, {
        'enabled': false,
        'automationEnabled': true,
        'level': 2,
      });
    });

    test('updates focus policy without changing focus ownership', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/audio-focus-policy-update');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      await adapter.setAudioFocusHandling(
        null,
        automationEnabled: false,
        level: 4,
      );

      expect(calls.single.method, 'setAudioFocusHandling');
      expect(calls.single.arguments, {
        'enabled': null,
        'automationEnabled': false,
        'level': 4,
      });
    });

    test('forwards temporary deck EQ overlays and clear commands', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/deck-eq-overlay');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      await adapter.setDeckEqOverlay(
        deck: 'active',
        centersHz: <double>[100, 1000],
        gainsDb: <double>[-3, 3],
      );
      await adapter.clearDeckEqOverlay(deck: 'standby');

      expect(calls.map((call) => call.method), [
        'setDeckEqOverlay',
        'clearDeckEqOverlay',
      ]);
      expect(calls.first.arguments, {
        'deck': 'active',
        'centersHz': <double>[100, 1000],
        'gainsDb': <double>[-3, 3],
      });
      expect(calls.last.arguments, {'deck': 'standby'});
    });

    test('rejected partial gain update does not poison later updates', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/gain-transaction');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      await adapter.setGainFactors(
        trackLevel: 0.8,
        preamp: 1.2,
        sleepFade: 0.9,
        focusDuck: 0.5,
      );

      await expectLater(
        adapter.setGainFactors(preamp: 5.0),
        throwsArgumentError,
      );
      await adapter.setGainFactors(focusDuck: 0.2);

      expect(calls, hasLength(2));
      expect(calls.last.arguments, {
        'trackLevel': 0.8,
        'preamp': 1.2,
        'sleepFade': 0.9,
        'focusDuck': 0.2,
      });
    });

    test('native gain rejection preserves last accepted factor set', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/native-gain-rejection');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        // First gain update is accepted; the second is explicitly rejected.
        return calls.length != 2;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      await adapter.setGainFactors(
        trackLevel: 0.8,
        preamp: 1.2,
        sleepFade: 0.9,
        focusDuck: 0.5,
      );

      await expectLater(
        adapter.setGainFactors(preamp: 1.5),
        throwsA(isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'MEDIA3_COMMAND_REJECTED',
        )),
      );

      // A subsequent partial update must be based on the last native-accepted
      // state, not the rejected candidate.
      await adapter.setGainFactors(focusDuck: 0.2);
      expect(calls, hasLength(3));
      // The rejected command must contain the candidate preamp value.
      expect(calls[1].arguments, {
        'trackLevel': 0.8,
        'preamp': 1.5,
        'sleepFade': 0.9,
        'focusDuck': 0.5,
      });
      // The next partial update must retain the last accepted preamp value.
      expect(calls[2].arguments, {
        'trackLevel': 0.8,
        'preamp': 1.2,
        'sleepFade': 0.9,
        'focusDuck': 0.2,
      });
    });

    test('serializes concurrent partial gain updates against accepted state', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test.resonate/concurrent-gain-updates');
      final calls = <MethodCall>[];
      final firstCallGate = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (calls.length == 1) await firstCallGate.future;
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final adapter = Media3MusicProviderAdapter(
        client: Media3PlaybackClient(methodChannel: channel),
      );
      final preampUpdate = adapter.setGainFactors(preamp: 1.4);
      final duckUpdate = adapter.setGainFactors(focusDuck: 0.3);

      // The second command must wait until the first candidate is accepted.
      await Future<void>.delayed(Duration.zero);
      expect(calls, hasLength(1));
      firstCallGate.complete();
      await Future.wait<void>([preampUpdate, duckUpdate]);

      expect(calls, hasLength(2));
      expect(calls[0].arguments, {
        'trackLevel': 1.0,
        'preamp': 1.4,
        'sleepFade': 1.0,
        'focusDuck': 1.0,
      });
      expect(calls[1].arguments, {
        'trackLevel': 1.0,
        'preamp': 1.4,
        'sleepFade': 1.0,
        'focusDuck': 0.3,
      });
    });

    test('repeat policy has explicit native values', () {
      expect(PlaybackQueueRepeatMode.off.nativeValue, 'off');
      expect(PlaybackQueueRepeatMode.one.nativeValue, 'one');
      expect(PlaybackQueueRepeatMode.all.nativeValue, 'all');
    });
  });
}
