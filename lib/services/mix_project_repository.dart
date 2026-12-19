import 'package:sqflite/sqflite.dart';

import '../models/mix_project.dart';
import 'backup_change_tracker.dart';
import 'database_helper.dart';

/// Raised when a project was changed by another editor since it was loaded.
class MixProjectRevisionConflict implements Exception {
  const MixProjectRevisionConflict({
    required this.projectId,
    required this.expectedRevision,
    required this.actualRevision,
  });

  final String projectId;
  final int expectedRevision;
  final int actualRevision;

  @override
  String toString() =>
      'Mix project $projectId changed (expected revision '
      '$expectedRevision, found $actualRevision). Reload before saving.';
}

/// Durable SQLite storage for editable DJ mix documents.
///
/// A project is stored as one validated JSON document plus indexed metadata.
/// Each save is atomic and uses optimistic revision checking so a stale editor
/// cannot silently overwrite a newer project.
class MixProjectRepository {
  MixProjectRepository({DatabaseHelper? databaseHelper})
      : _databaseHelper = databaseHelper ?? DatabaseHelper();

  static const String tableName = DatabaseHelper.tableDjMixProjects;

  final DatabaseHelper _databaseHelper;

  Future<MixProject?> load(String projectId) async {
    if (projectId.trim().isEmpty) {
      throw ArgumentError.value(projectId, 'projectId', 'Must not be blank.');
    }
    final rows = await (await _databaseHelper.database).query(
      tableName,
      columns: const ['document_json'],
      where: 'id = ?',
      whereArgs: [projectId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return MixProject.fromJson(rows.first['document_json'] as String);
  }

  /// Returns projects newest-modified first without touching library records.
  Future<List<MixProject>> listProjects({int limit = 100}) async {
    if (limit < 1 || limit > 1000) {
      throw ArgumentError.value(limit, 'limit', 'Must be between 1 and 1000.');
    }
    final rows = await (await _databaseHelper.database).query(
      tableName,
      columns: const ['document_json'],
      orderBy: 'modified_at DESC, id ASC',
      limit: limit,
    );
    return List<MixProject>.unmodifiable(
      rows.map((row) => MixProject.fromJson(row['document_json'] as String)),
    );
  }

  /// Creates a new project without ever replacing an existing project ID.
  Future<MixProject> create(MixProject project) async {
    project.validate();
    final now = DateTime.now().toUtc();
    final createdAt = project.createdAt;
    final created = _copyProject(
      project,
      revision: 1,
      modifiedAt: now.isBefore(createdAt) ? createdAt : now,
    );
    await (await _databaseHelper.database).insert(
      tableName,
      _rowFor(created),
    );
    BackupChangeTracker.changed(progress: true);
    return created;
  }

  /// Inserts a new project at revision 1 or updates an existing project.
  ///
  /// For updates, [expectedRevision] defaults to [project.revision]. The
  /// returned document contains the incremented revision and persisted time.
  Future<MixProject> save(
    MixProject project, {
    int? expectedRevision,
  }) async {
    project.validate();
    final db = await _databaseHelper.database;
    final persisted = await db.transaction<MixProject>((txn) async {
      final rows = await txn.query(
        tableName,
        columns: const ['revision'],
        where: 'id = ?',
        whereArgs: [project.id],
        limit: 1,
      );
      final now = DateTime.now().toUtc();
      final modifiedAt =
          now.isBefore(project.createdAt) ? project.createdAt : now;

      if (rows.isEmpty) {
        if (expectedRevision != null && expectedRevision != 0) {
          throw MixProjectRevisionConflict(
            projectId: project.id,
            expectedRevision: expectedRevision,
            actualRevision: 0,
          );
        }
        final created = _copyProject(
          project,
          revision: 1,
          modifiedAt: modifiedAt,
        );
        await txn.insert(tableName, _rowFor(created));
        return created;
      }

      final actualRevision = (rows.first['revision'] as num).toInt();
      final expected = expectedRevision ?? project.revision;
      if (expected != actualRevision) {
        throw MixProjectRevisionConflict(
          projectId: project.id,
          expectedRevision: expected,
          actualRevision: actualRevision,
        );
      }
      final updated = _copyProject(
        project,
        revision: actualRevision + 1,
        modifiedAt: modifiedAt,
      );
      final changed = await txn.update(
        tableName,
        _rowFor(updated),
        where: 'id = ? AND revision = ?',
        whereArgs: [project.id, actualRevision],
      );
      if (changed != 1) {
        throw MixProjectRevisionConflict(
          projectId: project.id,
          expectedRevision: expected,
          actualRevision: actualRevision,
        );
      }
      return updated;
    });
    BackupChangeTracker.changed(progress: true);
    return persisted;
  }

  Future<MixProject> rename(
    String projectId,
    String newName, {
    required int expectedRevision,
  }) async {
    final current = await load(projectId);
    if (current == null) {
      throw StateError('Mix project $projectId no longer exists.');
    }
    final renamed = _copyProject(
      current,
      name: newName,
      revision: current.revision,
      modifiedAt: current.modifiedAt,
    );
    return save(renamed, expectedRevision: expectedRevision);
  }

  /// Creates an independent editable copy with a caller-provided unique ID.
  Future<MixProject> duplicate(
    String projectId, {
    required String newId,
    required String newName,
  }) async {
    if (newId.trim().isEmpty || newName.trim().isEmpty) {
      throw ArgumentError('A non-empty new project ID and name are required.');
    }
    final source = await load(projectId);
    if (source == null) {
      throw StateError('Mix project $projectId no longer exists.');
    }
    final now = DateTime.now().toUtc();
    return create(_copyProject(
      source,
      id: newId,
      name: newName,
      revision: 1,
      createdAt: now,
      modifiedAt: now,
      exportIds: const [],
    ));
  }

  /// Deletes only the project document; source songs and playlists are untouched.
  Future<bool> delete(
    String projectId, {
    int? expectedRevision,
  }) async {
    if (projectId.trim().isEmpty) {
      throw ArgumentError.value(projectId, 'projectId', 'Must not be blank.');
    }
    final deleted = await (await _databaseHelper.database).transaction<int>(
      (txn) async {
        if (expectedRevision != null) {
          final rows = await txn.query(
            tableName,
            columns: const ['revision'],
            where: 'id = ?',
            whereArgs: [projectId],
            limit: 1,
          );
          if (rows.isEmpty) return 0;
          final actual = (rows.first['revision'] as num).toInt();
          if (actual != expectedRevision) {
            throw MixProjectRevisionConflict(
              projectId: projectId,
              expectedRevision: expectedRevision,
              actualRevision: actual,
            );
          }
        }
        return txn.delete(
          tableName,
          where: 'id = ?',
          whereArgs: [projectId],
        );
      },
    );
    if (deleted > 0) BackupChangeTracker.changed(progress: true);
    return deleted > 0;
  }

  Map<String, Object?> _rowFor(MixProject project) => {
        'id': project.id,
        'name': project.name,
        'created_at': project.createdAt.toUtc().toIso8601String(),
        'modified_at': project.modifiedAt.toUtc().toIso8601String(),
        'revision': project.revision,
        'schema_version': project.schemaVersion,
        'document_json': project.toJson(),
      };

  MixProject _copyProject(
    MixProject source, {
    String? id,
    String? name,
    DateTime? createdAt,
    DateTime? modifiedAt,
    int? revision,
    List<String>? exportIds,
  }) =>
      MixProject(
        id: id ?? source.id,
        name: name ?? source.name,
        createdAt: createdAt ?? source.createdAt,
        modifiedAt: modifiedAt ?? source.modifiedAt,
        creationMode: source.creationMode,
        revision: revision ?? source.revision,
        tracks: source.tracks,
        transitions: source.transitions,
        settings: source.settings,
        automation: source.automation,
        analysisSnapshotVersion: source.analysisSnapshotVersion,
        rendererVersion: source.rendererVersion,
        exportIds: exportIds ?? source.exportIds,
        sourcePlaylistId: source.sourcePlaylistId,
      );
}
