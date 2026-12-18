import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:resonate/models/song.dart';
import 'package:resonate/services/database_helper.dart';

void main() {
  late Database db;
  final helper = DatabaseHelper();

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await helper.createForTesting(db);
    DatabaseHelper.databaseForTesting = db;
  });

  tearDown(() async {
    await db.close();
  });

  test('scan refreshes metadata without replacing user activity or cached art', () async {
    final original = Song(
      id: 'content://media/external/audio/media/42',
      title: 'Old title',
      artist: 'Old artist',
      album: 'Old album',
      filePath: 'content://media/external/audio/media/42',
      duration: const Duration(minutes: 3),
      dateAdded: DateTime.utc(2026, 1, 1),
      albumArt: 'cached-art',
    );
    const fingerprint = 'scan-v1';
    await helper.commitLibraryScanBatch(
      fingerprint: fingerprint,
      lastMediaId: 42,
      songs: [original],
    );
    await db.update('songs', {
      'play_count': 17,
      'last_played': '2026-12-01T12:00:00.000Z',
    }, where: 'id = ?', whereArgs: [original.id]);
    await db.insert('favorites', {
      'song_id': original.id,
      'date_added': '2026-12-01T12:00:00.000Z',
    });

    final refreshed = Song(
      id: original.id,
      title: 'New title',
      artist: 'New artist',
      album: 'New album',
      filePath: original.filePath,
      duration: const Duration(minutes: 4),
      dateAdded: DateTime.utc(2026, 2, 1),
      albumArt: null,
    );
    await helper.commitLibraryScanBatch(
      fingerprint: fingerprint,
      lastMediaId: 42,
      songs: [refreshed],
    );

    final row = (await db.query('songs', where: 'id = ?', whereArgs: [original.id])).single;
    expect(row['title'], 'New title');
    expect(row['artist'], 'New artist');
    expect(row['album'], 'New album');
    expect(row['duration'], const Duration(minutes: 4).inMilliseconds);
    expect(row['date_added'], DateTime.utc(2026, 1, 1).toIso8601String());
    expect(row['album_art'], 'cached-art');
    expect(row['play_count'], 17);
    expect(row['last_played'], '2026-12-01T12:00:00.000Z');
    expect(await db.query('favorites'), hasLength(1));
  });

  test('unknown SAF duration does not erase a known duration', () async {
    final original = Song(
      id: 'content://media/external/audio/media/7',
      title: 'Known track',
      artist: 'Artist',
      album: 'Album',
      filePath: 'content://media/external/audio/media/7',
      duration: const Duration(minutes: 5),
      dateAdded: DateTime.utc(2026, 1, 1),
    );
    const fingerprint = 'scan-v1';
    await helper.commitLibraryScanBatch(
      fingerprint: fingerprint,
      lastMediaId: 7,
      songs: [original],
    );
    await helper.commitLibraryScanBatch(
      fingerprint: fingerprint,
      lastMediaId: 7,
      songs: [
        Song(
          id: original.id,
          title: original.title,
          artist: original.artist,
          album: original.album,
          filePath: original.filePath,
          duration: Duration.zero,
          dateAdded: DateTime.utc(2026, 1, 2),
        ),
      ],
    );

    final row = (await db.query('songs', where: 'id = ?', whereArgs: [original.id])).single;
    expect(row['duration'], const Duration(minutes: 5).inMilliseconds);
  });
}
