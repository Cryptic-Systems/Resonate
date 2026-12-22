import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:resonate/services/database_helper.dart';

class _FakeDatabase implements Database {
  bool _open = true;

  @override
  bool get isOpen => _open;

  @override
  Future<void> close() async {
    _open = false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  tearDown(() {
    DatabaseHelper.databaseForTesting = _FakeDatabase();
  });

  test('database callers wait until restore replacement has finished', () async {
    final original = _FakeDatabase();
    DatabaseHelper.databaseForTesting = original;

    await DatabaseHelper.closeForRestore();
    expect(original.isOpen, isFalse);

    var completed = false;
    final pending = DatabaseHelper().database.then((database) {
      completed = true;
      return database;
    });
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse,
        reason: 'A background database caller must not reopen the path during native replacement.');

    DatabaseHelper.finishRestore();
    final restored = _FakeDatabase();
    DatabaseHelper.databaseForTesting = restored;

    expect(await pending, same(restored));
    expect(completed, isTrue);
  });

  test('successful database restore notification advances the refresh generation', () async {
    final generation = DatabaseHelper.restoreGeneration.value;
    var notifications = 0;
    void listener() => notifications++;
    DatabaseHelper.restoreGeneration.addListener(listener);

    try {
      DatabaseHelper.signalDatabaseRestored();

      expect(DatabaseHelper.restoreGeneration.value, generation + 1);
      expect(notifications, 1);
    } finally {
      DatabaseHelper.restoreGeneration.removeListener(listener);
    }
  });

  test('database remains fail-closed after an unsuccessful restore rollback', () async {
    DatabaseHelper.databaseForTesting = _FakeDatabase();
    await DatabaseHelper.closeForRestore();
    DatabaseHelper.finishRestore(failure: StateError('rollback unavailable'));

    await expectLater(
      DatabaseHelper().database,
      throwsA(isA<StateError>().having(
        (error) => error.message,
        'message',
        contains('Restart Resonate'),
      )),
    );
  });
}
