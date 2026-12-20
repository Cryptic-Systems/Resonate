import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

import '../models/song.dart';
import '../models/playlist.dart';
import '../models/listening_event.dart';
import '../models/dj_analysis.dart';
import '../dj_engine/analysis/dj_waveform_chunk.dart';
import '../dj_engine/analysis/dj_waveform_storage_policy.dart';
import 'backup_change_tracker.dart';

class DatabaseHelper {
  static const _databaseName = 'resonate.db';
  static const _databaseVersion = 11;
  static const String tableSongs = 'songs';
  static const String tablePlaylists = 'playlists';
  static const String tablePlaylistSongs = 'playlist_songs';
  static const String tableFavorites = 'favorites';
  static const String tableListeningEvents = 'listening_events';
  static const String tableSongDjAnalysis = 'song_dj_analysis';
  static const String tableSongDjProfiles = 'song_dj_profiles';
  static const String tableDjWaveformChunks = 'dj_waveform_chunks';
  static const String tableDjWaveformManifests = 'dj_waveform_manifests';
  static const String tableDjMixProjects = 'dj_mix_projects';
  static const String columnDjSongId = 'song_id';
  static const String columnDjBpm = 'bpm';
  static const String columnDjBpmConfidence = 'bpm_confidence';
  static const String columnDjBeatOffsetMs = 'beat_offset_ms';
  static const String columnDjKeyRoot = 'key_root';
  static const String columnDjKeyMode = 'key_mode';
  static const String columnDjKeyConfidence = 'key_confidence';
  static const String columnDjAnalyzedAt = 'analyzed_at';
  static const String columnDjAnalysisVersion = 'analysis_version';
  static const String columnDjBpmSource = 'bpm_source';
  static const String columnDjFileSizeBytes = 'file_size_bytes';
  static const String columnDjDurationMs = 'duration_ms';
  static const String columnDjEnergy = 'energy';
  static const String columnDjLoudness = 'loudness';
  static const String columnDjIntroHintMs = 'intro_hint_ms';
  static const String columnDjOutroHintMs = 'outro_hint_ms';
  static const String columnDjSectionHint = 'section_hint';
  static const String columnDjProfileSongId = 'song_id';
  static const String columnDjProfileFingerprint = 'fingerprint';
  static const String columnDjProfileDurationMs = 'duration_ms';
  static const String columnDjProfileAnalyzedAt = 'analyzed_at';
  static const String columnDjProfileAnalysisVersion = 'analysis_version';
  static const String columnDjProfileJson = 'profile_json';
  static const String columnSongId = 'id';
  static const String columnSongTitle = 'title';
  static const String columnSongArtist = 'artist';
  static const String columnSongAlbum = 'album';
  static const String columnSongFilePath = 'file_path';
  static const String columnSongDuration = 'duration';
  static const String columnSongDateAdded = 'date_added';
  static const String columnSongAlbumArt = 'album_art';
  static const String columnSongPlayCount = 'play_count';
  static const String columnSongLastPlayed = 'last_played';
  static const String columnPlaylistId = 'id';
  static const String columnPlaylistName = 'name';
  static const String columnPlaylistCreatedAt = 'created_at';
  static const String columnPlaylistDescription = 'description';
  static const String columnPlaylistSongPlaylistId = 'playlist_id';
  static const String columnPlaylistSongSongId = 'song_id';
  static const String columnPlaylistSongPosition = 'position';
  static const String columnFavoriteSongId = 'song_id';
  static const String columnFavoriteDateAdded = 'date_added';
  static const String columnEventId = 'id';
  static const String columnEventSongId = 'song_id';
  static const String columnEventPreviousSongId = 'previous_song_id';
  static const String columnEventStartedAt = 'started_at';
  static const String columnEventEndedAt = 'ended_at';
  static const String columnEventDurationPlayedMs = 'duration_played_ms';
  static const String columnEventSongDurationMs = 'song_duration_ms';
  static const String columnEventCompletionRatio = 'completion_ratio';
  static const String columnEventCompleted = 'completed';
  static const String columnEventSkipped = 'skipped';
  static const String columnEventSkipPositionMs = 'skip_position_ms';
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  factory DatabaseHelper() => _instance;
  DatabaseHelper._internal();
  static Database? _database;
  static Future<Database>? _databaseOpening;
  static Completer<void>? _restoreGate;
  static Object? _restoreFailure;

  /// Broadcasts successful recovery database replacement to long-lived providers.
  static final ValueNotifier<int> restoreGeneration = ValueNotifier<int>(0);

  static void signalDatabaseRestored() {
    restoreGeneration.value++;
  }
  bool _healthy = true;
  String? _lastDatabaseError;

  bool get isHealthy => _healthy;
  String? get lastDatabaseError => _lastDatabaseError;

  void _markDatabaseFailure(String operation, Object error) {
    _healthy = false;
    _lastDatabaseError = '$operation: $error';
  }

  void _markDatabaseSuccess() {
    _healthy = true;
    _lastDatabaseError = null;
  }
  /// Closes the cached handle and blocks new opens while a recovery database
  /// is being activated or rolled back. This prevents background library work
  /// from reopening the old path during the native file replacement window.
  static Future<void> closeForRestore() async {
    if (_restoreGate != null) {
      throw StateError('A library database restore is already in progress.');
    }
    final gate = Completer<void>();
    _restoreGate = gate;
    try {
      // An open may have started immediately before the gate was raised.
      // Wait for it, then close the resulting handle before native replacement.
      Database? openingDatabase;
      final opening = _databaseOpening;
      if (opening != null) {
        try {
          openingDatabase = await opening;
        } catch (_) {
          // A failed concurrent open leaves no handle to close.
        }
      }
      final current = _database ?? openingDatabase;
      _database = null;
      if (current != null && current.isOpen) {
        await current.close();
      }
    } catch (_) {
      finishRestore();
      rethrow;
    }
  }

  /// Releases database callers after restore commit/rollback. If rollback failed,
  /// keep the database unavailable until startup journal recovery succeeds.
  static void finishRestore({Object? failure}) {
    _restoreFailure = failure;
    final gate = _restoreGate;
    _restoreGate = null;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  static void clearRestoreFailure() {
    _restoreFailure = null;
  }

  Future<Database> get database async {
    try {
      while (true) {
        final failure = _restoreFailure;
        if (failure != null) {
          throw StateError(
            'The library database is blocked because restore rollback failed. '
            'Restart Resonate to retry recovery. Details: $failure',
          );
        }
        final gate = _restoreGate;
        if (gate != null) {
          await gate.future;
          continue;
        }
        final current = _database;
        if (current != null && current.isOpen) {
          _markDatabaseSuccess();
          return current;
        }

        final opening = _databaseOpening ??= _initDatabase();
        try {
          final opened = await opening;
          // A restore may have raised its gate while this open was in flight.
          // Do not publish the handle; closeForRestore owns its closure.
          if (_restoreGate != null) continue;
          _database ??= opened;
          _markDatabaseSuccess();
          return _database!;
        } finally {
          if (identical(_databaseOpening, opening)) {
            _databaseOpening = null;
          }
        }
      }
    } catch (e) {
      _markDatabaseFailure('open_database', e);
      rethrow;
    }
  }
  Future<Database> _initDatabase() async {
    final databasesPath = await getDatabasesPath();
    return openDatabase(join(databasesPath, _databaseName), version: _databaseVersion, onCreate: _onCreate, onUpgrade: _onUpgrade);
  }
  Future<void> _onCreate(Database db, int version) async {
    await db.execute('CREATE TABLE $tableSongs ($columnSongId TEXT PRIMARY KEY, $columnSongTitle TEXT NOT NULL, $columnSongArtist TEXT, $columnSongAlbum TEXT, $columnSongFilePath TEXT NOT NULL UNIQUE, $columnSongDuration INTEGER, $columnSongDateAdded TEXT, $columnSongAlbumArt TEXT, $columnSongPlayCount INTEGER DEFAULT 0, $columnSongLastPlayed TEXT)');
    await db.execute('CREATE TABLE $tablePlaylists ($columnPlaylistId TEXT PRIMARY KEY, $columnPlaylistName TEXT NOT NULL, $columnPlaylistCreatedAt TEXT NOT NULL, $columnPlaylistDescription TEXT)');
    await db.execute('CREATE TABLE $tablePlaylistSongs ($columnPlaylistSongPlaylistId TEXT NOT NULL, $columnPlaylistSongSongId TEXT NOT NULL, $columnPlaylistSongPosition INTEGER, PRIMARY KEY ($columnPlaylistSongPlaylistId, $columnPlaylistSongSongId), FOREIGN KEY ($columnPlaylistSongPlaylistId) REFERENCES $tablePlaylists($columnPlaylistId), FOREIGN KEY ($columnPlaylistSongSongId) REFERENCES $tableSongs($columnSongId))');
    await db.execute('CREATE TABLE $tableFavorites ($columnFavoriteSongId TEXT PRIMARY KEY, $columnFavoriteDateAdded TEXT NOT NULL, FOREIGN KEY ($columnFavoriteSongId) REFERENCES $tableSongs($columnSongId))');
    await db.execute('CREATE TABLE $tableListeningEvents ($columnEventId TEXT PRIMARY KEY, $columnEventSongId TEXT NOT NULL, $columnEventPreviousSongId TEXT, $columnEventStartedAt TEXT NOT NULL, $columnEventEndedAt TEXT, $columnEventDurationPlayedMs INTEGER NOT NULL DEFAULT 0, $columnEventSongDurationMs INTEGER NOT NULL DEFAULT 0, $columnEventCompletionRatio REAL NOT NULL DEFAULT 0, $columnEventCompleted INTEGER NOT NULL DEFAULT 0, $columnEventSkipped INTEGER NOT NULL DEFAULT 0, $columnEventSkipPositionMs INTEGER, FOREIGN KEY ($columnEventSongId) REFERENCES $tableSongs($columnSongId))');
    await db.execute('CREATE TABLE $tableSongDjAnalysis ($columnDjSongId TEXT PRIMARY KEY, $columnDjBpm REAL, $columnDjBpmConfidence REAL NOT NULL DEFAULT 0, $columnDjBeatOffsetMs INTEGER, $columnDjKeyRoot INTEGER, $columnDjKeyMode TEXT, $columnDjKeyConfidence REAL NOT NULL DEFAULT 0, $columnDjAnalyzedAt TEXT, $columnDjAnalysisVersion INTEGER NOT NULL DEFAULT 0, $columnDjBpmSource TEXT, $columnDjFileSizeBytes INTEGER, $columnDjDurationMs INTEGER, $columnDjEnergy REAL, $columnDjLoudness REAL, $columnDjIntroHintMs INTEGER, $columnDjOutroHintMs INTEGER, $columnDjSectionHint TEXT, FOREIGN KEY ($columnDjSongId) REFERENCES $tableSongs($columnSongId))');
    await db.execute('CREATE TABLE $tableSongDjProfiles ($columnDjProfileSongId TEXT PRIMARY KEY, $columnDjProfileFingerprint TEXT, $columnDjProfileDurationMs INTEGER, $columnDjProfileAnalyzedAt TEXT, $columnDjProfileAnalysisVersion INTEGER NOT NULL DEFAULT 0, $columnDjProfileJson TEXT NOT NULL, FOREIGN KEY ($columnDjProfileSongId) REFERENCES $tableSongs($columnSongId))');
    await _createDjWaveformTables(db);
    await _createDjMixProjectTable(db);
    for (final sql in ['CREATE INDEX idx_songs_title ON $tableSongs($columnSongTitle)', 'CREATE INDEX idx_songs_artist ON $tableSongs($columnSongArtist)', 'CREATE INDEX idx_playlists_name ON $tablePlaylists($columnPlaylistName)', 'CREATE INDEX idx_favorites_date_added ON $tableFavorites($columnFavoriteDateAdded)', 'CREATE INDEX idx_events_song ON $tableListeningEvents($columnEventSongId)', 'CREATE INDEX idx_events_previous_song ON $tableListeningEvents($columnEventPreviousSongId)', 'CREATE INDEX idx_events_started_at ON $tableListeningEvents($columnEventStartedAt)']) { await db.execute(sql); }
  }
  @visibleForTesting
  static set databaseForTesting(Database database) {
    _database = database;
    _databaseOpening = null;
    _restoreFailure = null;
    final gate = _restoreGate;
    _restoreGate = null;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  @visibleForTesting
  Future<void> upgradeForTesting(Database db, int oldVersion, int newVersion) =>
      _onUpgrade(db, oldVersion, newVersion);

  @visibleForTesting
  Future<void> createForTesting(Database db) => _onCreate(db, _databaseVersion);

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('CREATE TABLE $tableListeningEvents ($columnEventId TEXT PRIMARY KEY, $columnEventSongId TEXT NOT NULL, $columnEventPreviousSongId TEXT, $columnEventStartedAt TEXT NOT NULL, $columnEventEndedAt TEXT, $columnEventDurationPlayedMs INTEGER NOT NULL DEFAULT 0, $columnEventSongDurationMs INTEGER NOT NULL DEFAULT 0, $columnEventCompletionRatio REAL NOT NULL DEFAULT 0, $columnEventCompleted INTEGER NOT NULL DEFAULT 0, $columnEventSkipped INTEGER NOT NULL DEFAULT 0, $columnEventSkipPositionMs INTEGER, FOREIGN KEY ($columnEventSongId) REFERENCES $tableSongs($columnSongId))');
      for (final sql in ['CREATE INDEX idx_events_song ON $tableListeningEvents($columnEventSongId)', 'CREATE INDEX idx_events_previous_song ON $tableListeningEvents($columnEventPreviousSongId)', 'CREATE INDEX idx_events_started_at ON $tableListeningEvents($columnEventStartedAt)']) { await db.execute(sql); }
    }
    if (oldVersion < 3) {
      await db.execute('CREATE TABLE $tableFavorites ($columnFavoriteSongId TEXT PRIMARY KEY, $columnFavoriteDateAdded TEXT NOT NULL, FOREIGN KEY ($columnFavoriteSongId) REFERENCES $tableSongs($columnSongId))');
      await db.execute('CREATE INDEX idx_favorites_date_added ON $tableFavorites($columnFavoriteDateAdded)');
    }
    if (oldVersion < 4) {
      await db.execute('CREATE TABLE IF NOT EXISTS $tableSongDjAnalysis ($columnDjSongId TEXT PRIMARY KEY, $columnDjBpm REAL, $columnDjBpmConfidence REAL NOT NULL DEFAULT 0, $columnDjBeatOffsetMs INTEGER, $columnDjKeyRoot INTEGER, $columnDjKeyMode TEXT, $columnDjAnalyzedAt TEXT, FOREIGN KEY ($columnDjSongId) REFERENCES $tableSongs($columnSongId))');
    }
    if (oldVersion < 5) {
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjAnalysisVersion INTEGER NOT NULL DEFAULT 0'); } catch (_) {}
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjBpmSource TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjFileSizeBytes INTEGER'); } catch (_) {}
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjDurationMs INTEGER'); } catch (_) {}
    }
    if (oldVersion < 6) {
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjEnergy REAL'); } catch (_) {}
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjLoudness REAL'); } catch (_) {}
    }
    if (oldVersion < 7) {
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjIntroHintMs INTEGER'); } catch (_) {}
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjOutroHintMs INTEGER'); } catch (_) {}
      try { await db.execute('ALTER TABLE $tableSongDjAnalysis ADD COLUMN $columnDjSectionHint TEXT'); } catch (_) {}
    }
    if (oldVersion < 8) {
      await db.execute('CREATE TABLE IF NOT EXISTS $tableSongDjProfiles ($columnDjProfileSongId TEXT PRIMARY KEY, $columnDjProfileFingerprint TEXT, $columnDjProfileDurationMs INTEGER, $columnDjProfileAnalyzedAt TEXT, $columnDjProfileAnalysisVersion INTEGER NOT NULL DEFAULT 0, $columnDjProfileJson TEXT NOT NULL, FOREIGN KEY ($columnDjProfileSongId) REFERENCES $tableSongs($columnSongId))');
    }
    if (oldVersion < 9) {
      await _createDjWaveformTables(db);
    }
    if (oldVersion < 10) {
      // Older or test-created databases may not have the optional analysis
      // table yet. Only migrate it when it exists; don't hide actual ALTER
      // failures for a table that is present.
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        [tableSongDjAnalysis],
      );
      if (tables.isNotEmpty) {
        final columns = await db.rawQuery(
          'PRAGMA table_info($tableSongDjAnalysis)',
        );
        final hasKeyConfidence = columns.any(
          (column) => column['name'] == columnDjKeyConfidence,
        );
        if (!hasKeyConfidence) {
          await db.execute(
            'ALTER TABLE $tableSongDjAnalysis ADD COLUMN '
            '$columnDjKeyConfidence REAL NOT NULL DEFAULT 0',
          );
        }
      }
    }
    if (oldVersion < 11) {
      await _createDjMixProjectTable(db);
    }
  }

  Future<void> _createDjMixProjectTable(Database db) async {
    await db.execute(
      'CREATE TABLE IF NOT EXISTS $tableDjMixProjects ('
      'id TEXT PRIMARY KEY, '
      'name TEXT NOT NULL, '
      'created_at TEXT NOT NULL, '
      'modified_at TEXT NOT NULL, '
      'revision INTEGER NOT NULL CHECK(revision >= 1), '
      'schema_version INTEGER NOT NULL CHECK(schema_version >= 1), '
      'document_json TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dj_mix_projects_modified '
      'ON $tableDjMixProjects(modified_at DESC)',
    );
  }

  Future<void> _createDjWaveformTables(Database db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS $tableDjWaveformChunks (song_id TEXT NOT NULL, analysis_version INTEGER NOT NULL, chunk_index INTEGER NOT NULL CHECK(chunk_index >= 0), requested_start_ms INTEGER NOT NULL CHECK(requested_start_ms >= 0), requested_end_ms INTEGER NOT NULL CHECK(requested_end_ms > requested_start_ms), actual_start_ms INTEGER NOT NULL CHECK(actual_start_ms >= 0), actual_end_ms INTEGER NOT NULL CHECK(actual_end_ms > actual_start_ms), source_fingerprint TEXT, duration_ms INTEGER NOT NULL CHECK(duration_ms > 0), sample_rate INTEGER NOT NULL CHECK(sample_rate > 0), channels INTEGER NOT NULL CHECK(channels BETWEEN 1 AND 8), peaks_json TEXT NOT NULL, completed_at TEXT NOT NULL, schema_version INTEGER NOT NULL, PRIMARY KEY(song_id, analysis_version, chunk_index), FOREIGN KEY(song_id) REFERENCES $tableSongs($columnSongId))');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_dj_waveform_chunks_range ON $tableDjWaveformChunks(song_id, analysis_version, actual_start_ms, actual_end_ms)');
    await db.execute('CREATE TABLE IF NOT EXISTS $tableDjWaveformManifests (song_id TEXT NOT NULL, analysis_version INTEGER NOT NULL, source_fingerprint TEXT, duration_ms INTEGER NOT NULL CHECK(duration_ms > 0), schema_version INTEGER NOT NULL, expected_chunk_count INTEGER NOT NULL CHECK(expected_chunk_count > 0), completed_indices_json TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY(song_id, analysis_version), FOREIGN KEY(song_id) REFERENCES $tableSongs($columnSongId))');
  }

  Future<int> insertListeningEvent(ListeningEvent event) async {
    try {
      final db = await database;
      final duplicate = await db.query(
        tableListeningEvents,
        columns: [columnEventId],
        where: '$columnEventSongId = ? AND $columnEventEndedAt IS NULL AND $columnEventStartedAt >= ?',
        whereArgs: [event.songId, event.startedAt.subtract(const Duration(seconds: 5)).toIso8601String()],
        limit: 1,
      );
      if (duplicate.isNotEmpty) return 0;
      final inserted = await db.insert(tableListeningEvents, event.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
      BackupChangeTracker.changed(progress: true);
      return inserted;
    } catch (e) { _markDatabaseFailure('database_operation', e);
      print('Error inserting listening event: $e');
      return -1;
    }
  }
  Future<int> updateListeningEvent(ListeningEvent event) async { try { final count = await (await database).update(tableListeningEvents, event.toMap(), where: '$columnEventId = ?', whereArgs: [event.id]); if (count > 0) BackupChangeTracker.changed(progress: true); return count; } catch (e) { _markDatabaseFailure('database_operation', e); print('Error updating listening event: $e'); return -1; } }
  Future<List<ListeningEvent>> getRecentListeningEvents({int limit = 100}) async { try { final maps = await (await database).query(tableListeningEvents, orderBy: '$columnEventStartedAt DESC', limit: limit); return maps.map(ListeningEvent.fromMap).toList(); } catch (e) { _markDatabaseFailure('database_operation', e); print('Error fetching listening events: $e'); return []; } }
  Future<List<ListeningEvent>> getListeningHistory({int limit = 200, int offset = 0}) async { try { final maps = await (await database).query(tableListeningEvents, orderBy: '$columnEventStartedAt DESC', limit: limit, offset: offset); return maps.map(ListeningEvent.fromMap).toList(); } catch (e) { _markDatabaseFailure('database_operation', e); print('Error fetching listening history: $e'); return []; } }
  /// Aggregated listening evidence for one artist. Uses all recorded events,
  /// not a UI-limited recent-history sample.
  Future<Map<String, dynamic>> getArtistListeningStats(String artist) async {
    try {
      final rows = await (await database).rawQuery(
        '''SELECT
          COUNT(e.$columnEventId) AS events,
          COALESCE(AVG(e.$columnEventCompletionRatio), 0) AS avg_completion,
          COALESCE(SUM(CASE WHEN e.$columnEventSkipped = 1 THEN 1 ELSE 0 END), 0) AS skipped,
          COALESCE(SUM(e.$columnEventDurationPlayedMs), 0) AS played_ms,
          COUNT(DISTINCT e.$columnEventSongId) AS heard_tracks
        FROM $tableListeningEvents e
        INNER JOIN $tableSongs s ON s.$columnSongId = e.$columnEventSongId
        WHERE s.$columnSongArtist = ?''',
        [artist],
      );
      final row = rows.first;
      return {
        'events': (row['events'] as num?)?.toInt() ?? 0,
        'averageCompletion': (row['avg_completion'] as num?)?.toDouble() ?? 0.0,
        'skipped': (row['skipped'] as num?)?.toInt() ?? 0,
        'playedMs': (row['played_ms'] as num?)?.toInt() ?? 0,
        'heardTracks': (row['heard_tracks'] as num?)?.toInt() ?? 0,
      };
    } catch (e) {
      _markDatabaseFailure('artist_listening_stats', e);
      return const {
        'events': 0,
        'averageCompletion': 0.0,
        'skipped': 0,
        'playedMs': 0,
        'heardTracks': 0,
      };
    }
  }

  Future<Map<String, dynamic>> getListeningHistoryStatistics() async { try { final db = await database; final rows = await db.rawQuery('SELECT COUNT(*) AS events, COALESCE(SUM($columnEventDurationPlayedMs),0) AS played_ms, COALESCE(SUM(CASE WHEN $columnEventCompleted = 1 THEN 1 ELSE 0 END),0) AS completed, COALESCE(SUM(CASE WHEN $columnEventSkipped = 1 THEN 1 ELSE 0 END),0) AS skipped FROM $tableListeningEvents'); final r = rows.first; return {'events': (r['events'] as num?)?.toInt() ?? 0, 'playedMs': (r['played_ms'] as num?)?.toInt() ?? 0, 'completed': (r['completed'] as num?)?.toInt() ?? 0, 'skipped': (r['skipped'] as num?)?.toInt() ?? 0}; } catch (e) { _markDatabaseFailure('database_operation', e); return {'events': 0, 'playedMs': 0, 'completed': 0, 'skipped': 0}; } }
  Future<int> clearListeningHistory() async { try { final count = await (await database).delete(tableListeningEvents); if (count > 0) BackupChangeTracker.changed(progress: true); return count; } catch (e) { _markDatabaseFailure('database_operation', e); print('Error clearing listening history: $e'); return -1; } }
  Future<List<Map<String, dynamic>>> getTransitionCounts(String songId) async { try { return await (await database).rawQuery('SELECT $columnEventSongId AS next_song_id, COUNT(*) AS transition_count FROM $tableListeningEvents WHERE $columnEventPreviousSongId = ? GROUP BY $columnEventSongId ORDER BY transition_count DESC', [songId]); } catch (e) { _markDatabaseFailure('database_operation', e); return []; } }

  static const String _tableLibraryScanState = 'library_scan_state_v1';
  static const String _tableLibraryScanSeen = 'library_scan_seen_v1';

  Future<void> _ensureLibraryScanTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $_tableLibraryScanState (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        fingerprint TEXT NOT NULL,
        last_media_id INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $_tableLibraryScanSeen (
        fingerprint TEXT NOT NULL,
        song_id TEXT NOT NULL,
        PRIMARY KEY (fingerprint, song_id)
      )
    ''');
  }

  Future<int> prepareLibraryScan(String fingerprint) async {
    final db = await database;
    await _ensureLibraryScanTables(db);
    return db.transaction((txn) async {
      final rows = await txn.query(_tableLibraryScanState, where: 'id = 1', limit: 1);
      if (rows.isEmpty || rows.first['fingerprint'] != fingerprint) {
        await txn.delete(_tableLibraryScanSeen);
        await txn.delete(_tableLibraryScanState);
        await txn.insert(_tableLibraryScanState, {
          'id': 1,
          'fingerprint': fingerprint,
          'last_media_id': 0,
        });
        return 0;
      }
      return (rows.first['last_media_id'] as num).toInt();
    });
  }

  Future<int> commitLibraryScanBatch({
    required String fingerprint,
    required int lastMediaId,
    required List<Song> songs,
  }) async {
    final db = await database;
    await _ensureLibraryScanTables(db);
    var changed = false;
    final inserted = await db.transaction((txn) async {
      var inserted = 0;
      for (final song in songs) {
        final rowId = await txn.insert(tableSongs, {
          columnSongId: song.id,
          columnSongTitle: song.title,
          columnSongArtist: song.artist,
          columnSongAlbum: song.album,
          columnSongFilePath: song.filePath,
          columnSongDuration: song.duration.inMilliseconds,
          columnSongDateAdded: song.dateAdded.toIso8601String(),
          columnSongAlbumArt: song.albumArt,
          columnSongPlayCount: 0,
          columnSongLastPlayed: null,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        if (rowId > 0) {
          inserted++;
          changed = true;
        } else {
          // Refresh only fields owned by the media scan. Replacing the whole
          // song row would reset play counts and last-played state and could
          // break favorites, playlists, and listening-history relationships.
          // Unknown SAF metadata and zero-duration placeholders must not erase
          // better values already obtained from MediaStore or an earlier scan.
          final existingRows = await txn.query(
            tableSongs,
            columns: [
              columnSongTitle,
              columnSongArtist,
              columnSongAlbum,
              columnSongDuration,
            ],
            where: '$columnSongId = ?',
            whereArgs: [song.id],
            limit: 1,
          );
          if (existingRows.isNotEmpty) {
            final existing = existingRows.single;
            final metadata = <String, Object?>{};
            if (song.title.isNotEmpty &&
                song.title != 'Unknown Title' &&
                existing[columnSongTitle] != song.title) {
              metadata[columnSongTitle] = song.title;
            }
            if (song.artist.isNotEmpty &&
                song.artist != 'Unknown Artist' &&
                existing[columnSongArtist] != song.artist) {
              metadata[columnSongArtist] = song.artist;
            }
            if (song.album.isNotEmpty &&
                song.album != 'Unknown Album' &&
                existing[columnSongAlbum] != song.album) {
              metadata[columnSongAlbum] = song.album;
            }
            if (song.duration.inMilliseconds > 0 &&
                existing[columnSongDuration] != song.duration.inMilliseconds) {
              metadata[columnSongDuration] = song.duration.inMilliseconds;
            }
            if (metadata.isNotEmpty) {
              await txn.update(
                tableSongs,
                metadata,
                where: '$columnSongId = ?',
                whereArgs: [song.id],
              );
              changed = true;
            }
          }
        }
        await txn.insert(_tableLibraryScanSeen, {
          'fingerprint': fingerprint,
          'song_id': song.id,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await txn.update(
        _tableLibraryScanState,
        {'last_media_id': lastMediaId},
        where: 'id = 1 AND fingerprint = ?',
        whereArgs: [fingerprint],
      );
      return inserted;
    });
    if (changed) BackupChangeTracker.changed(progress: true);
    return inserted;
  }

  Future<Set<String>> getLibraryScanDiscoveredSongIds(String fingerprint) async {
    final db = await database;
    await _ensureLibraryScanTables(db);
    final rows = await db.query(
      _tableLibraryScanSeen,
      columns: ['song_id'],
      where: 'fingerprint = ?',
      whereArgs: [fingerprint],
    );
    return rows.map((row) => row['song_id'] as String).toSet();
  }

  Future<void> clearLibraryScanCheckpoint(String fingerprint) async {
    final db = await database;
    await _ensureLibraryScanTables(db);
    await db.transaction((txn) async {
      await txn.delete(_tableLibraryScanSeen, where: 'fingerprint = ?', whereArgs: [fingerprint]);
      await txn.delete(_tableLibraryScanState, where: 'id = 1 AND fingerprint = ?', whereArgs: [fingerprint]);
    });
  }

  /// A restored library database may contain a scan cursor and discovered-ID
  /// set from another point in time or device. Never resume that cursor against
  /// the restored song table; force the next scan to start from MediaStore ID 0.
  Future<void> resetLibraryScanCheckpoints() async {
    final db = await database;
    await _ensureLibraryScanTables(db);
    await db.transaction((txn) async {
      await txn.delete(_tableLibraryScanSeen);
      await txn.delete(_tableLibraryScanState);
    });
  }

  Future<int> insertSong(Song song) async { try { final id = await (await database).insert(tableSongs, {columnSongId:song.id,columnSongTitle:song.title,columnSongArtist:song.artist,columnSongAlbum:song.album,columnSongFilePath:song.filePath,columnSongDuration:song.duration.inMilliseconds,columnSongDateAdded:song.dateAdded.toIso8601String(),columnSongAlbumArt:song.albumArt,columnSongPlayCount:0,columnSongLastPlayed:null}, conflictAlgorithm: ConflictAlgorithm.ignore); if (id > 0) BackupChangeTracker.changed(progress: true); return id; } catch (e) { _markDatabaseFailure('database_operation', e); print('Error inserting song: $e'); return -1; } }
  Future<int> insertSongs(List<Song> songs) async { final db=await database; var count=0; for(final song in songs){try{await db.insert(tableSongs,{columnSongId:song.id,columnSongTitle:song.title,columnSongArtist:song.artist,columnSongAlbum:song.album,columnSongFilePath:song.filePath,columnSongDuration:song.duration.inMilliseconds,columnSongDateAdded:song.dateAdded.toIso8601String(),columnSongAlbumArt:song.albumArt,columnSongPlayCount:0,columnSongLastPlayed:null},conflictAlgorithm:ConflictAlgorithm.ignore);count++;}catch(e){_markDatabaseFailure('database_operation',e);print('Error inserting song ${song.title}: $e');}} if (count > 0) BackupChangeTracker.changed(progress: true); return count; }
  Future<List<Song>> getAllSongs() async { try { return (await (await database).query(tableSongs,orderBy:'$columnSongTitle ASC')).map(_songFromMap).toList(); } catch(e){_markDatabaseFailure('database_operation',e);print('Error fetching all songs: $e');return [];} }
  Future<List<Song>> searchSongs(String query) async { try { final q='%$query%'; return (await (await database).query(tableSongs,where:'$columnSongTitle LIKE ? OR $columnSongArtist LIKE ? OR $columnSongAlbum LIKE ?',whereArgs:[q,q,q],orderBy:'$columnSongTitle ASC')).map(_songFromMap).toList(); }catch(e){_markDatabaseFailure('database_operation',e);return [];} }
  Future<List<Song>> getSongsByArtist(String artist) async { try{return (await (await database).query(tableSongs,where:'$columnSongArtist = ?',whereArgs:[artist],orderBy:'$columnSongTitle ASC')).map(_songFromMap).toList();}catch(e){_markDatabaseFailure('database_operation',e);return [];} }
  Future<List<Song>> getSongsByAlbum(String album) async { try{return (await (await database).query(tableSongs,where:'$columnSongAlbum = ?',whereArgs:[album],orderBy:'$columnSongTitle ASC')).map(_songFromMap).toList();}catch(e){_markDatabaseFailure('database_operation',e);return [];} }
  Future<int> updateSongPlayCount(String songId) async {
    try {
      final db = await database;
      final rows = await db.query(tableSongs, columns: [columnSongLastPlayed], where: '$columnSongId = ?', whereArgs: [songId], limit: 1);
      if (rows.isEmpty) return 0;
      final last = DateTime.tryParse(rows.first[columnSongLastPlayed]?.toString() ?? '');
      if (last != null && DateTime.now().difference(last).inSeconds < 5) return 0;
      final count = await db.rawUpdate('UPDATE $tableSongs SET $columnSongPlayCount=COALESCE($columnSongPlayCount,0)+1,$columnSongLastPlayed=? WHERE $columnSongId=?',[DateTime.now().toIso8601String(),songId]);
      if (count > 0) BackupChangeTracker.changed(progress: true);
      return count;
    } catch(e){_markDatabaseFailure('database_operation',e);return -1;}
  }
  Future<int> deleteSong(String songId) async {
    try {
      final db = await database;
      final deleted = await db.transaction((txn) async {
        await txn.delete(tableDjWaveformChunks, where: 'song_id = ?', whereArgs: [songId]);
        await txn.delete(tableDjWaveformManifests, where: 'song_id = ?', whereArgs: [songId]);
        await txn.delete(
          tableListeningEvents,
          where: '$columnEventSongId = ? OR $columnEventPreviousSongId = ?',
          whereArgs: [songId, songId],
        );
        await txn.delete(
          tablePlaylistSongs,
          where: '$columnPlaylistSongSongId = ?',
          whereArgs: [songId],
        );
        await txn.delete(tableFavorites, where: '$columnFavoriteSongId = ?', whereArgs: [songId]);
        await txn.delete(
          tableSongDjProfiles,
          where: '$columnDjProfileSongId = ?',
          whereArgs: [songId],
        );
        await txn.delete(tableSongDjAnalysis, where: '$columnDjSongId = ?', whereArgs: [songId]);
        return txn.delete(tableSongs, where: '$columnSongId = ?', whereArgs: [songId]);
      });
      if (deleted > 0) BackupChangeTracker.changed(progress: true);
      return deleted;
    } catch (e) {
      _markDatabaseFailure('database_operation', e);
      return -1;
    }
  }
  Future<int> insertPlaylist(Playlist playlist) async { try{final id = await (await database).insert(tablePlaylists,{columnPlaylistId:playlist.id,columnPlaylistName:playlist.name,columnPlaylistCreatedAt:playlist.createdAt.toIso8601String(),columnPlaylistDescription:playlist.description},conflictAlgorithm:ConflictAlgorithm.replace); BackupChangeTracker.changed(progress: true); return id;}catch(e){_markDatabaseFailure('database_operation',e);return -1;} }
  Future<List<Playlist>> getAllPlaylists() async { try{return (await (await database).query(tablePlaylists,orderBy:'$columnPlaylistName ASC')).map(_playlistFromMap).toList();}catch(e){_markDatabaseFailure('database_operation',e);return [];} }
  Future<int> addSongToPlaylist(String playlistId,String songId,int position) async { try{final id = await (await database).insert(tablePlaylistSongs,{columnPlaylistSongPlaylistId:playlistId,columnPlaylistSongSongId:songId,columnPlaylistSongPosition:position},conflictAlgorithm:ConflictAlgorithm.ignore); if (id > 0) BackupChangeTracker.changed(progress: true); return id;}catch(e){_markDatabaseFailure('database_operation',e);return -1;} }
  Future<List<Song>> getPlaylistSongs(String playlistId) async { try{return (await (await database).rawQuery('SELECT s.* FROM $tableSongs s INNER JOIN $tablePlaylistSongs ps ON s.$columnSongId=ps.$columnPlaylistSongSongId WHERE ps.$columnPlaylistSongPlaylistId=? ORDER BY ps.$columnPlaylistSongPosition ASC',[playlistId])).map(_songFromMap).toList();}catch(e){_markDatabaseFailure('database_operation',e);return [];} }
  Future<int> removeSongFromPlaylist(String playlistId, String songId) async {
    try {
      final count = await (await database).delete(
        tablePlaylistSongs,
        where: '$columnPlaylistSongPlaylistId = ? AND $columnPlaylistSongSongId = ?',
        whereArgs: [playlistId, songId],
      );
      if (count > 0) BackupChangeTracker.changed(progress: true);
      return count;
    } catch (e) {
      _markDatabaseFailure('database_operation', e);
      return -1;
    }
  }
  Future<int> deletePlaylist(String playlistId) async { try{final db=await database;await db.delete(tablePlaylistSongs,where:'$columnPlaylistSongPlaylistId = ?',whereArgs:[playlistId]);final count = await db.delete(tablePlaylists,where:'$columnPlaylistId = ?',whereArgs:[playlistId]); if (count > 0) BackupChangeTracker.changed(progress: true); return count;}catch(e){_markDatabaseFailure('database_operation',e);return -1;} }
  Future<int> addFavorite(String songId) async { try{final id = await (await database).insert(tableFavorites,{columnFavoriteSongId:songId,columnFavoriteDateAdded:DateTime.now().toIso8601String()},conflictAlgorithm:ConflictAlgorithm.ignore); if (id > 0) BackupChangeTracker.changed(progress: true); return id;}catch(e){_markDatabaseFailure('database_operation',e);return -1;} }
  Future<List<Song>> getFavoriteSongs() async { try{return (await (await database).rawQuery('SELECT s.* FROM $tableSongs s INNER JOIN $tableFavorites f ON s.$columnSongId=f.$columnFavoriteSongId ORDER BY s.$columnSongTitle ASC')).map(_songFromMap).toList();}catch(e){_markDatabaseFailure('database_operation',e);return [];} }
  Future<bool> isFavorite(String songId) async { try{return (await (await database).query(tableFavorites,where:'$columnFavoriteSongId = ?',whereArgs:[songId],limit:1)).isNotEmpty;}catch(e){_markDatabaseFailure('database_operation',e);return false;} }
  Future<int> removeFavorite(String songId) async { try{final count = await (await database).delete(tableFavorites,where:'$columnFavoriteSongId = ?',whereArgs:[songId]); if (count > 0) BackupChangeTracker.changed(progress: true); return count;}catch(e){_markDatabaseFailure('database_operation',e);return -1;} }
  Future<Map<String,dynamic>> getStatistics() async { try{final db=await database;final totalSongs=Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $tableSongs'))??0;final totalPlaylists=Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $tablePlaylists'))??0;final favoriteCount=Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $tableFavorites'))??0;final totalPlayCount=Sqflite.firstIntValue(await db.rawQuery('SELECT COALESCE(SUM($columnSongPlayCount),0) FROM $tableSongs'))??0;return {'totalSongs':totalSongs,'totalPlaylists':totalPlaylists,'favoriteCount':favoriteCount,'totalPlayCount':totalPlayCount};}catch(e){_markDatabaseFailure('database_operation',e);return {'totalSongs':0,'totalPlaylists':0,'favoriteCount':0,'totalPlayCount':0};} }
  Song _songFromMap(Map<String,dynamic> map) => Song(id:map[columnSongId] as String,title:map[columnSongTitle] as String,artist:map[columnSongArtist]?.toString() ?? 'Unknown Artist',album:map[columnSongAlbum]?.toString() ?? 'Unknown Album',filePath:map[columnSongFilePath] as String,duration:Duration(milliseconds:(map[columnSongDuration] as num?)?.toInt()??0),dateAdded:DateTime.tryParse(map[columnSongDateAdded]?.toString()??'')??DateTime.now(),albumArt:map[columnSongAlbumArt]?.toString());
  Playlist _playlistFromMap(Map<String,dynamic> map) => Playlist(id:map[columnPlaylistId] as String,name:map[columnPlaylistName] as String,songIds:const [],createdAt:DateTime.tryParse(map[columnPlaylistCreatedAt]?.toString()??'')??DateTime.now(),description:map[columnPlaylistDescription]?.toString());


  /// Starts or resumes one waveform manifest. A changed source identity
  /// invalidates only waveform rows for this song/version, never DJ metadata.
  Future<void> prepareDjWaveformManifest({
    required DjWaveformIdentity identity,
    required int expectedChunkCount,
  }) async {
    if (identity.songId.trim().isEmpty ||
        identity.analysisVersion <= 0 ||
        identity.durationMs <= 0 ||
        expectedChunkCount <= 0 ||
        expectedChunkCount > 2250 ||
        identity.schemaVersion != 1) {
      throw ArgumentError('Invalid DJ waveform manifest identity');
    }
    try {
      final db = await database;
      var manifestChanged = false;
      await db.transaction((txn) async {
        final rows = await txn.query(
          tableDjWaveformManifests,
          where: 'song_id = ? AND analysis_version = ?',
          whereArgs: [identity.songId, identity.analysisVersion],
          limit: 1,
        );
        var reusable = false;
        if (rows.isNotEmpty) {
          final row = rows.first;
          reusable = row['source_fingerprint'] == identity.sourceFingerprint &&
              row['duration_ms'] == identity.durationMs &&
              row['schema_version'] == identity.schemaVersion &&
              row['expected_chunk_count'] == expectedChunkCount;
        }
        if (!reusable) {
          manifestChanged = true;
          await txn.delete(
            tableDjWaveformChunks,
            where: 'song_id = ? AND analysis_version = ?',
            whereArgs: [identity.songId, identity.analysisVersion],
          );
          await txn.delete(
            tableDjWaveformManifests,
            where: 'song_id = ? AND analysis_version = ?',
            whereArgs: [identity.songId, identity.analysisVersion],
          );
          await txn.insert(tableDjWaveformManifests, {
            'song_id': identity.songId,
            'analysis_version': identity.analysisVersion,
            'source_fingerprint': identity.sourceFingerprint,
            'duration_ms': identity.durationMs,
            'schema_version': identity.schemaVersion,
            'expected_chunk_count': expectedChunkCount,
            'completed_indices_json': jsonEncode(const <int>[]),
            'updated_at': DateTime.now().toIso8601String(),
          });
        }
      });
      if (manifestChanged) BackupChangeTracker.changed(progress: true);
    } catch (e) {
      _markDatabaseFailure('prepare_dj_waveform_manifest', e);
      rethrow;
    }
  }

  /// Returns only completed indices for the exact active source identity.
  Future<Set<int>> getDjWaveformCompletedIndices({
    required DjWaveformIdentity identity,
    required int expectedChunkCount,
  }) async {
    try {
      final rows = await (await database).query(
        tableDjWaveformManifests,
        where: 'song_id = ? AND analysis_version = ?',
        whereArgs: [identity.songId, identity.analysisVersion],
        limit: 1,
      );
      if (rows.isEmpty) return <int>{};
      final row = rows.first;
      if (row['source_fingerprint'] != identity.sourceFingerprint ||
          row['duration_ms'] != identity.durationMs ||
          row['schema_version'] != identity.schemaVersion ||
          row['expected_chunk_count'] != expectedChunkCount) {
        return <int>{};
      }
      final decoded = jsonDecode(
        row['completed_indices_json']?.toString() ?? '[]',
      );
      if (decoded is! List) return <int>{};
      return decoded
          .whereType<num>()
          .map((value) => value.toInt())
          .where((index) => index >= 0 && index < expectedChunkCount)
          .toSet();
    } catch (e) {
      _markDatabaseFailure('get_dj_waveform_completed_indices', e);
      rethrow;
    }
  }

  /// Persists one bounded chunk and its manifest completion atomically.
  Future<void> upsertDjWaveformChunk({
    required DjWaveformChunk chunk,
    required int expectedChunkCount,
    bool Function()? shouldCommit,
  }) async {
    if (shouldCommit != null && !shouldCommit()) return;
    if (chunk.chunkIndex < 0 ||
        chunk.chunkIndex >= expectedChunkCount ||
        chunk.requestedStartMs < 0 ||
        chunk.requestedEndMs <= chunk.requestedStartMs ||
        chunk.requestedEndMs > chunk.durationMs ||
        chunk.actualStartMs < 0 ||
        chunk.actualEndMs <= chunk.actualStartMs ||
        chunk.actualEndMs > chunk.durationMs ||
        chunk.actualStartMs > chunk.requestedStartMs ||
        chunk.actualEndMs < chunk.requestedEndMs ||
        chunk.sampleRate < 8000 ||
        chunk.sampleRate > 192000 ||
        chunk.channels < 1 ||
        chunk.channels > 8 ||
        chunk.peaks.isEmpty ||
        chunk.peaks.length > DjWaveformChunk.maxPeakCount ||
        chunk.peaks.any((peak) => !peak.isFinite || peak < 0 || peak > 1)) {
      throw ArgumentError('Invalid or incomplete DJ waveform chunk payload');
    }
    try {
      final db = await database;
      await db.transaction((txn) async {
        final manifests = await txn.query(
          tableDjWaveformManifests,
          where: 'song_id = ? AND analysis_version = ?',
          whereArgs: [chunk.songId, chunk.analysisVersion],
          limit: 1,
        );
        if (manifests.isEmpty) {
          throw StateError('Waveform manifest must be prepared before chunk writes');
        }
        final manifest = manifests.first;
        if (shouldCommit != null && !shouldCommit()) {
          throw StateError('Waveform chunk job was cancelled before commit');
        }
        if (manifest['source_fingerprint'] != chunk.sourceFingerprint ||
            manifest['duration_ms'] != chunk.durationMs ||
            manifest['schema_version'] != chunk.schemaVersion ||
            manifest['expected_chunk_count'] != expectedChunkCount) {
          throw StateError('Waveform chunk identity no longer matches manifest');
        }

        await txn.insert(tableDjWaveformChunks, {
          'song_id': chunk.songId,
          'analysis_version': chunk.analysisVersion,
          'chunk_index': chunk.chunkIndex,
          'requested_start_ms': chunk.requestedStartMs,
          'requested_end_ms': chunk.requestedEndMs,
          'actual_start_ms': chunk.actualStartMs,
          'actual_end_ms': chunk.actualEndMs,
          'source_fingerprint': chunk.sourceFingerprint,
          'duration_ms': chunk.durationMs,
          'sample_rate': chunk.sampleRate,
          'channels': chunk.channels,
          'peaks_json': jsonEncode(chunk.peaks),
          'completed_at': chunk.completedAt.toIso8601String(),
          'schema_version': chunk.schemaVersion,
        }, conflictAlgorithm: ConflictAlgorithm.replace);

        if (shouldCommit != null && !shouldCommit()) {
          throw StateError('Waveform chunk job was cancelled during commit');
        }
        final decoded = jsonDecode(
          manifest['completed_indices_json']?.toString() ?? '[]',
        );
        final completed = decoded is List
            ? decoded.whereType<num>().map((value) => value.toInt()).toSet()
            : <int>{};
        completed
          ..removeWhere((index) => index < 0 || index >= expectedChunkCount)
          ..add(chunk.chunkIndex);
        final ordered = completed.toList()..sort();
        await txn.update(
          tableDjWaveformManifests,
          {
            'completed_indices_json': jsonEncode(ordered),
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'song_id = ? AND analysis_version = ?',
          whereArgs: [chunk.songId, chunk.analysisVersion],
        );
      });
      BackupChangeTracker.changed(progress: true);
    } catch (e) {
      _markDatabaseFailure('upsert_dj_waveform_chunk', e);
      rethrow;
    }
  }

  /// Loads only waveform chunks intersecting the requested timeline range,
  /// with a hard-bounded chunk overscan. Rows from stale identities are hidden.
  Future<List<DjWaveformChunk>> getDjWaveformChunksInRange({
    required DjWaveformIdentity identity,
    required int startMs,
    required int endMs,
    int overscanChunks = 2,
  }) async {
    if (identity.songId.trim().isEmpty ||
        identity.durationMs <= 0 ||
        startMs < 0 ||
        endMs <= startMs ||
        startMs >= identity.durationMs ||
        identity.schemaVersion != 1) {
      return const <DjWaveformChunk>[];
    }
    final boundedStart = startMs.clamp(0, identity.durationMs).toInt();
    final boundedEnd = endMs.clamp(0, identity.durationMs).toInt();
    if (boundedEnd <= boundedStart) return const <DjWaveformChunk>[];
    final overscan = overscanChunks.clamp(0, 2).toInt();
    const chunkDurationMs = 8000;
    final firstIndex = (boundedStart ~/ chunkDurationMs - overscan).clamp(0, 2249);
    final lastIndex = (((boundedEnd - 1) ~/ chunkDurationMs) + overscan)
        .clamp(firstIndex, 2249);
    try {
      final rows = await (await database).query(
        tableDjWaveformChunks,
        where: 'song_id = ? AND analysis_version = ? AND chunk_index BETWEEN ? AND ?',
        whereArgs: [identity.songId, identity.analysisVersion, firstIndex, lastIndex],
        orderBy: 'chunk_index ASC',
        // The LRU cache is intentionally small, but a full-track overview
        // must read every persisted chunk. Bound this query by the per-track
        // storage ceiling, not the in-memory cache capacity.
        limit: DjWaveformStoragePolicy.maxChunksPerTrack,
      );
      final chunks = <DjWaveformChunk>[];
      for (final row in rows) {
        if (row['source_fingerprint'] != identity.sourceFingerprint ||
            row['duration_ms'] != identity.durationMs ||
            row['schema_version'] != identity.schemaVersion) {
          continue;
        }
        try {
          final decodedPeaks = jsonDecode(row['peaks_json']?.toString() ?? '[]');
          if (decodedPeaks is! List) continue;
          final peaks = decodedPeaks.whereType<num>().map((value) => value.toDouble()).toList(growable: false);
          final chunk = DjWaveformChunk(
            songId: row['song_id']?.toString() ?? '',
            analysisVersion: (row['analysis_version'] as num).toInt(),
            chunkIndex: (row['chunk_index'] as num).toInt(),
            requestedStartMs: (row['requested_start_ms'] as num).toInt(),
            requestedEndMs: (row['requested_end_ms'] as num).toInt(),
            actualStartMs: (row['actual_start_ms'] as num).toInt(),
            actualEndMs: (row['actual_end_ms'] as num).toInt(),
            sourceFingerprint: row['source_fingerprint']?.toString(),
            durationMs: (row['duration_ms'] as num).toInt(),
            schemaVersion: (row['schema_version'] as num).toInt(),
            sampleRate: (row['sample_rate'] as num).toInt(),
            channels: (row['channels'] as num).toInt(),
            peaks: peaks,
            completedAt: DateTime.tryParse(row['completed_at']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
          );
          // Keep the selected overscan chunks. The SQL index window is
          // already bounded to the requested range plus the policy cap.
          if (identity.matches(chunk, expectedSchemaVersion: identity.schemaVersion) &&
              const DjWaveformStoragePolicy().isValidChunk(chunk)) {
            chunks.add(chunk);
          }
        } catch (_) {
          // A malformed row is treated as an uncovered interval, never data.
          continue;
        }
      }
      return List<DjWaveformChunk>.unmodifiable(chunks);
    } catch (e) {
      _markDatabaseFailure('get_dj_waveform_chunks_in_range', e);
      rethrow;
    }
  }

  /// Evicts oldest waveform peak rows only; compact DJ profiles are untouched.
  /// Chunk deletion and manifest index repair commit atomically.
  Future<int> pruneDjWaveformChunks({
    int maxChunks = DjWaveformStoragePolicy.maxChunksLibrary,
  }) async {
    final boundedMaximum =
        maxChunks.clamp(0, DjWaveformStoragePolicy.maxChunksLibrary).toInt();
    try {
      final db = await database;
      final removed = await db.transaction((txn) async {
        final countRows = await txn.rawQuery(
          'SELECT COUNT(*) AS chunk_count FROM $tableDjWaveformChunks',
        );
        final currentCount =
            (countRows.first['chunk_count'] as num?)?.toInt() ?? 0;
        final excess = currentCount - boundedMaximum;
        if (excess <= 0) return 0;

        final victims = await txn.query(
          tableDjWaveformChunks,
          columns: ['song_id', 'analysis_version', 'chunk_index'],
          orderBy: 'completed_at ASC, song_id ASC, analysis_version ASC, chunk_index ASC',
          limit: excess,
        );
        final removedByManifest = <String, Set<int>>{};
        for (final row in victims) {
          final songId = row['song_id']?.toString() ?? '';
          final version = (row['analysis_version'] as num).toInt();
          final index = (row['chunk_index'] as num).toInt();
          await txn.delete(
            tableDjWaveformChunks,
            where: 'song_id = ? AND analysis_version = ? AND chunk_index = ?',
            whereArgs: [songId, version, index],
          );
          removedByManifest.putIfAbsent('$songId:$version', () => <int>{})
            ..add(index);
        }

        for (final entry in removedByManifest.entries) {
          final split = entry.key.lastIndexOf(':');
          final songId = entry.key.substring(0, split);
          final version = int.parse(entry.key.substring(split + 1));
          final manifests = await txn.query(
            tableDjWaveformManifests,
            columns: ['completed_indices_json'],
            where: 'song_id = ? AND analysis_version = ?',
            whereArgs: [songId, version],
            limit: 1,
          );
          if (manifests.isEmpty) continue;
          final decoded = jsonDecode(
            manifests.first['completed_indices_json']?.toString() ?? '[]',
          );
          final completed = decoded is List
              ? decoded.whereType<num>().map((value) => value.toInt()).toSet()
              : <int>{};
          completed.removeAll(entry.value);
          final ordered = completed.toList()..sort();
          await txn.update(
            tableDjWaveformManifests,
            {
              'completed_indices_json': jsonEncode(ordered),
              'updated_at': DateTime.now().toIso8601String(),
            },
            where: 'song_id = ? AND analysis_version = ?',
            whereArgs: [songId, version],
          );
        }
        return victims.length;
      });
      if (removed > 0) BackupChangeTracker.changed(progress: true);
      return removed;
    } catch (e) {
      _markDatabaseFailure('prune_dj_waveform_chunks', e);
      rethrow;
    }
  }

  Future<String?> getDjProfileJson(String songId) async {
    try {
      final rows = await (await database).query(
        tableSongDjProfiles,
        where: '$columnDjProfileSongId = ?',
        whereArgs: [songId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return rows.first[columnDjProfileJson]?.toString();
    } catch (e) {
      _markDatabaseFailure('database_operation', e);
      return null;
    }
  }

  Future<void> upsertDjProfileJson({
    required String songId,
    required String? fingerprint,
    required int? durationMs,
    required DateTime analyzedAt,
    required int analysisVersion,
    required String profileJson,
    bool Function()? shouldCommit,
  }) async {
    if (shouldCommit != null && !shouldCommit()) return;
    try {
      final db = await database;
      if (shouldCommit != null && !shouldCommit()) return;
      await db.transaction((txn) async {
        if (shouldCommit != null && !shouldCommit()) return;
        await txn.insert(
          tableSongDjProfiles,
          {
            columnDjProfileSongId: songId,
            columnDjProfileFingerprint: fingerprint,
            columnDjProfileDurationMs: durationMs,
            columnDjProfileAnalyzedAt: analyzedAt.toIso8601String(),
            columnDjProfileAnalysisVersion: analysisVersion,
            columnDjProfileJson: profileJson,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        // Roll back if cancellation raced with the SQLite write.
        if (shouldCommit != null && !shouldCommit()) {
          throw StateError('DJ profile write cancelled before transaction commit');
        }
      });
      BackupChangeTracker.changed(progress: true);
    } catch (e) {
      if (shouldCommit != null && !shouldCommit()) return;
      _markDatabaseFailure('database_operation', e);
      print('Error upserting dj profile: $e');
    }
  }

  Future<void> deleteDjProfile(String songId) async {
    try {
      final deleted = await (await database).delete(
        tableSongDjProfiles,
        where: '$columnDjProfileSongId = ?',
        whereArgs: [songId],
      );
      if (deleted > 0) BackupChangeTracker.changed(progress: true);
    } catch (e) {
      _markDatabaseFailure('database_operation', e);
    }
  }

  Future<DjAnalysis?> getDjAnalysis(String songId) async {
    try {
      final rows = await (await database).query(
        tableSongDjAnalysis,
        where: '$columnDjSongId = ?',
        whereArgs: [songId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return DjAnalysis.fromMap(rows.first);
    } catch (e) {
      _markDatabaseFailure('database_operation', e);
      return null;
    }
  }

  Future<void> upsertDjAnalysis(
    DjAnalysis analysis, {
    bool Function()? shouldCommit,
  }) async {
    if (shouldCommit != null && !shouldCommit()) return;
    try {
      final db = await database;
      if (shouldCommit != null && !shouldCommit()) return;
      await db.transaction((txn) async {
        if (shouldCommit != null && !shouldCommit()) return;
        await txn.insert(
          tableSongDjAnalysis,
          {
            columnDjSongId: analysis.songId,
            columnDjBpm: analysis.bpm,
            columnDjBpmConfidence: analysis.bpmConfidence,
            columnDjBeatOffsetMs: analysis.beatOffsetMs,
            columnDjKeyRoot: analysis.keyRoot,
            columnDjKeyMode: analysis.keyMode,
            columnDjKeyConfidence: analysis.keyConfidence,
            columnDjAnalyzedAt: analysis.analyzedAt?.toIso8601String(),
            columnDjAnalysisVersion: analysis.analysisVersion,
            columnDjBpmSource: analysis.bpmSource,
            columnDjFileSizeBytes: analysis.fileSizeBytes,
            columnDjDurationMs: analysis.durationMs,
            columnDjEnergy: analysis.energy,
            columnDjLoudness: analysis.loudness,
            columnDjIntroHintMs: analysis.introHintMs,
            columnDjOutroHintMs: analysis.outroHintMs,
            columnDjSectionHint: analysis.sectionHint,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        // Roll back if cancellation raced with the SQLite write.
        if (shouldCommit != null && !shouldCommit()) {
          throw StateError('DJ analysis write cancelled before transaction commit');
        }
      });
      BackupChangeTracker.changed(progress: true);
    } catch (e) {
      if (shouldCommit != null && !shouldCommit()) return;
      _markDatabaseFailure('database_operation', e);
      print('Error upserting dj analysis: $e');
    }
  }

  Future<void> deleteDjAnalysis(String songId) async {
    try {
      final deleted = await (await database).delete(
        tableSongDjAnalysis,
        where: '$columnDjSongId = ?',
        whereArgs: [songId],
      );
      if (deleted > 0) BackupChangeTracker.changed(progress: true);
    } catch (e) {
      _markDatabaseFailure('database_operation', e);
    }
  }

}
