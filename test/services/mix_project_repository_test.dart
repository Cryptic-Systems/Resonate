import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/mix_project.dart';
import 'package:resonate/services/backup_change_tracker.dart';
import 'package:resonate/services/database_helper.dart';
import 'package:resonate/services/mix_project_repository.dart';

void main() {
  late Database db;
  late MixProjectRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.databaseForTesting = db;
    await DatabaseHelper().createForTesting(db);
    repository = MixProjectRepository();
  });

  tearDown(() async {
    if (db.isOpen) await db.close();
  });

  MixProject draft({
    String id = 'mix-1',
    String name = 'Untitled mix',
    int revision = 1,
  }) {
    final created = DateTime.utc(2026, 12, 19, 8);
    return MixProject(
      id: id,
      name: name,
      createdAt: created,
      modifiedAt: created,
      revision: revision,
      creationMode: MixCreationMode.manual,
      tracks: [
        MixProjectTrack(
          id: 'occurrence-1',
          songId: 'library-song-1',
          title: 'Track One',
          artist: 'Artist',
          album: 'Album',
          durationMs: 180000,
        ),
        MixProjectTrack(
          id: 'occurrence-2',
          songId: 'library-song-2',
          title: 'Track Two',
          artist: 'Artist',
          album: 'Album',
          durationMs: 200000,
        ),
      ],
      transitions: [
        MixProjectTransition(
          id: 'transition-1',
          outgoingTrackId: 'occurrence-1',
          incomingTrackId: 'occurrence-2',
          startMs: 174000,
          durationMs: 6000,
        ),
      ],
      rendererVersion: 'test-renderer',
    );
  }

  test('saves and reopens the complete editable project document', () async {
    final saved = await repository.save(draft());

    expect(saved.revision, 1);
    final reopened = await repository.load('mix-1');
    expect(reopened, isNotNull);
    expect(reopened!.toJson(), saved.toJson());
    expect(reopened.tracks, hasLength(2));
    expect(reopened.transitions.single.kind,
        DjTransitionKind.safeCrossfade);
  });

  test('allows an incomplete draft to persist and reopen', () async {
    final now = DateTime.utc(2026, 12, 19);
    final empty = MixProject(
      id: 'empty-draft',
      name: 'Not finished',
      createdAt: now,
      creationMode: MixCreationMode.manual,
    );

    final saved = await repository.save(empty);
    final reopened = await repository.load(saved.id);

    expect(reopened, isNotNull);
    expect(reopened!.tracks, isEmpty);
    expect(reopened.transitions, isEmpty);
  });

  test('increments revisions and rejects stale editor writes', () async {
    final created = await repository.save(draft());
    final firstEdit = await repository.save(
      draft(name: 'First edit', revision: created.revision),
    );

    expect(firstEdit.revision, 2);
    await expectLater(
      repository.save(draft(name: 'Stale edit', revision: created.revision)),
      throwsA(isA<MixProjectRevisionConflict>()
          .having((error) => error.actualRevision, 'actualRevision', 2)),
    );

    expect((await repository.load('mix-1'))!.name, 'First edit');
  });

  test('rename and duplicate create independent project documents', () async {
    await repository.save(draft());
    final renamed = await repository.rename(
      'mix-1',
      'Renamed mix',
      expectedRevision: 1,
    );
    expect(renamed.name, 'Renamed mix');
    expect(renamed.revision, 2);

    final copy = await repository.duplicate(
      'mix-1',
      newId: 'mix-copy',
      newName: 'Working copy',
    );
    expect(copy.id, 'mix-copy');
    expect(copy.name, 'Working copy');
    expect(copy.revision, 1);
    expect(copy.tracks.map((track) => track.id),
        ['occurrence-1', 'occurrence-2']);
    expect(await repository.load('mix-1'), isNotNull);
  });

  test('duplicate refuses to overwrite an existing project ID', () async {
    await repository.save(draft(id: 'source', name: 'Source'));
    await repository.save(draft(id: 'reserved', name: 'Keep this project'));

    await expectLater(
      repository.duplicate(
        'source',
        newId: 'reserved',
        newName: 'Accidental overwrite',
      ),
      throwsA(isA<DatabaseException>()),
    );

    expect((await repository.load('reserved'))!.name, 'Keep this project');
  });

  test('delete supports revision checks and leaves library tables untouched',
      () async {
    await repository.save(draft());
    await db.insert(DatabaseHelper.tableSongs, {
      DatabaseHelper.columnSongId: 'library-song-1',
      DatabaseHelper.columnSongTitle: 'Track One',
      DatabaseHelper.columnSongFilePath: '/music/track-one.mp3',
    });

    await expectLater(
      repository.delete('mix-1', expectedRevision: 9),
      throwsA(isA<MixProjectRevisionConflict>()),
    );
    expect(await repository.delete('mix-1', expectedRevision: 1), isTrue);
    expect(await repository.load('mix-1'), isNull);

    final songs = await db.query(DatabaseHelper.tableSongs);
    expect(songs, hasLength(1));
  });

  test('lists projects by most recently modified', () async {
    final first = draft(id: 'first', name: 'First');
    final second = MixProject(
      id: 'second',
      name: 'Second',
      createdAt: DateTime.utc(2026, 12, 19, 9),
      modifiedAt: DateTime.utc(2026, 12, 19, 9),
    );
    await repository.save(first);
    await repository.save(second);

    final listed = await repository.listProjects();
    expect(listed.map((project) => project.id), ['second', 'first']);
  });

  test('database version 10 upgrades by adding the project table', () async {
    final legacyDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    try {
      await DatabaseHelper().upgradeForTesting(legacyDb, 10, 11);
      final tables = await legacyDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        [DatabaseHelper.tableDjMixProjects],
      );
      expect(tables, hasLength(1));
      final indexes = await legacyDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name = ?",
        ['idx_dj_mix_projects_modified'],
      );
      expect(indexes, hasLength(1));
    } finally {
      await legacyDb.close();
    }
  });
  test('project mutations notify the consent-gated progress backup tracker', () async {
    var progressChanges = 0;
    BackupChangeTracker.register(
      () {},
      onProgressChanged: () => progressChanges++,
    );

    final created = await repository.create(draft());
    expect(progressChanges, 1);

    final edited = await repository.save(
      draft(name: 'Edited mix', revision: created.revision),
    );
    expect(progressChanges, 2);

    await repository.delete(
      edited.id,
      expectedRevision: edited.revision,
    );
    expect(progressChanges, 3);
  });
}
