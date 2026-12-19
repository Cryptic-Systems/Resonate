import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/audio_file_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.aetherion.resonate/media_store');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('a completed empty scan is a valid empty result', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'scanAudio');
      return <dynamic>[];
    });

    final songs = await AudioFileService.scanAudioFiles(folderUris: []);

    expect(songs, isEmpty);
  });

  test('a failed native scan is surfaced instead of becoming empty success', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'MEDIA_STORE_SCAN_FAILED',
        message: 'MediaStore query failed',
      );
    });

    await expectLater(
      AudioFileService.scanAudioFiles(folderUris: []),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'MEDIA_STORE_SCAN_FAILED',
        ),
      ),
    );
  });

  test('paged scan returns a parsed batch and its durable cursor', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'scanAudioPage');
      expect(call.arguments, {
        'folders': <String>[],
        'minimumDurationMs': 30000,
        'afterId': 12,
        'pageSize': 2,
        'includeNonMusic': false,
      });
      return {
        'songs': [
          {
            'filePath': 'content://media/external/audio/media/13',
            'title': 'Track 13',
            'artist': 'Artist',
            'album': 'Album',
            'duration': 180000,
            'dateAdded': 1700000000,
          },
        ],
        'nextAfterId': 13,
        'hasMore': true,
      };
    });

    final page = await AudioFileService.scanAudioPage(
      folderUris: [],
      minimumDurationMs: 30000,
      afterId: 12,
      pageSize: 2,
    );

    expect((page['songs'] as List).single.id,
        'content://media/external/audio/media/13');
    expect(page['nextAfterId'], 13);
    expect(page['hasMore'], isTrue);
  });


  test('selected SAF folder results parse unusual-format tracks', () {
    final songs = AudioFileService.parseModeFolderResults([
        {
          'filePath': 'content://com.android.externalstorage.documents/tree/primary%3AMusic/document/primary%3AMusic%2Ftrack.dsf',
          'title': 'DSD Track',
          'artist': 'Artist',
          'album': 'Album',
          'duration': 240000,
          'dateAdded': 0,
        },
    ]);
    expect(songs, hasLength(1));
    expect(songs.single.title, 'DSD Track');
    expect(songs.single.filePath, contains('track.dsf'));
  });

  test('paged scan rejects a non-advancing cursor', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => {
              'songs': <dynamic>[],
              'nextAfterId': 12,
              'hasMore': true,
            });

    await expectLater(
      AudioFileService.scanAudioPage(
        folderUris: [],
        minimumDurationMs: 30000,
        afterId: 12,
      ),
      throwsA(isA<StateError>()),
    );
  });
}
