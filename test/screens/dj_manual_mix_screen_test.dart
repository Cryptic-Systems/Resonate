import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:resonate/models/mix_project.dart';
import 'package:resonate/providers/library_provider.dart';
import 'package:resonate/screens/dj_manual_mix_screen.dart';
import 'package:resonate/services/database_helper.dart';
import 'package:resonate/services/mix_project_repository.dart';

void main() {
  late Database database;
  late LibraryProvider library;
  late MixProjectRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'library_auto_scan': false});
    database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    DatabaseHelper.databaseForTesting = database;
    await DatabaseHelper().createForTesting(database);
    repository = MixProjectRepository();
  });

  tearDown(() async {
    library.dispose();
    if (database.isOpen) await database.close();
  });

  MixProject project() {
    final createdAt = DateTime.utc(2026, 12, 21);
    return MixProject(
      id: 'manual-screen-test',
      name: 'Manual screen test',
      createdAt: createdAt,
      rendererVersion: 'test-renderer',
      tracks: [
        MixProjectTrack(
          id: 'occurrence-a',
          songId: 'song-a',
          title: 'Track A',
          artist: 'Artist A',
          album: 'Album',
          durationMs: 180000,
        ),
        MixProjectTrack(
          id: 'occurrence-b',
          songId: 'song-b',
          title: 'Track B',
          artist: 'Artist B',
          album: 'Album',
          durationMs: 200000,
        ),
      ],
      transitions: [
        MixProjectTransition(
          id: 'transition-ab',
          outgoingTrackId: 'occurrence-a',
          incomingTrackId: 'occurrence-b',
          durationMs: 6000,
        ),
      ],
    );
  }

  testWidgets('manual screen exposes inclusion controls and persists the edited draft', (tester) async {
    final saved = await repository.create(project());
    library = LibraryProvider();

    await tester.pumpWidget(
      ChangeNotifierProvider<LibraryProvider>.value(
        value: library,
        child: MaterialApp(
          home: DjManualMixScreen(project: saved),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Track A'), findsOneWidget);
    expect(find.textContaining('Opening •'), findsOneWidget);
    expect(find.textContaining('Closing •'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Exclude from mix'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Track A (excluded)'), findsOneWidget);
    expect(find.textContaining('1 included'), findsOneWidget);
    final exportButton = tester.widget<IconButton>(
      find.byTooltip('Export mix to MP3'),
    );
    expect(exportButton.onPressed, isNull);

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Gain and playback rate'));
    await tester.pump(const Duration(milliseconds: 500));
    final gainField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Gain (dB)',
    );
    final rateField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Playback rate (×)',
    );
    await tester.enterText(gainField, '-3');
    await tester.enterText(rateField, '1.25');
    await tester.tap(find.text('Apply'));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Source cue in / out'));
    await tester.pump(const Duration(milliseconds: 500));
    final cueInField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Cue in (M:SS)',
    );
    final cueOutField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Cue out (M:SS)',
    );
    await tester.enterText(cueInField, '0:10');
    await tester.enterText(cueOutField, '2:30');
    await tester.tap(find.text('Apply'));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byTooltip('Save draft'));
    await tester.pump(const Duration(milliseconds: 500));

    final reopened = await repository.load(saved.id);
    expect(reopened, isNotNull);
    expect(reopened!.tracks.first.included, isFalse);
    expect(reopened.tracks.first.gainDb, -3);
    expect(reopened.tracks.first.playbackRate, 1.25);
    expect(reopened.tracks.first.cueInMs, 10000);
    expect(reopened.tracks.first.cueOutMs, 150000);
    expect(reopened.tracks.last.included, isTrue);
  });

  testWidgets('manual screen offers a safe copy when the saved revision is stale', (tester) async {
    final stale = await repository.create(project());
    final newer = MixProject(
      id: stale.id,
      name: 'Changed elsewhere',
      createdAt: stale.createdAt,
      modifiedAt: DateTime.utc(2026, 12, 21, 1),
      revision: stale.revision,
      rendererVersion: stale.rendererVersion,
      tracks: stale.tracks,
      transitions: stale.transitions,
      settings: stale.settings,
      automation: stale.automation,
    );
    await repository.save(newer);
    library = LibraryProvider();

    await tester.pumpWidget(
      ChangeNotifierProvider<LibraryProvider>.value(
        value: library,
        child: MaterialApp(
          home: DjManualMixScreen(project: stale),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byTooltip('Save draft'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('This mix changed elsewhere'), findsOneWidget);
    await tester.tap(find.text('Save my edits as copy'));
    await tester.pump(const Duration(milliseconds: 500));

    final projects = await repository.listProjects();
    expect(projects, hasLength(2));
    expect(projects.any((value) => value.id == stale.id), isTrue);
    expect(projects.any((value) => value.id != stale.id), isTrue);
    expect((await repository.load(stale.id))!.name, 'Changed elsewhere');
  });

  testWidgets('manual screen opens transition and mix settings editors', (tester) async {
    final saved = await repository.create(project());
    library = LibraryProvider();

    await tester.pumpWidget(
      ChangeNotifierProvider<LibraryProvider>.value(
        value: library,
        child: MaterialApp(
          home: DjManualMixScreen(project: saved),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Transition settings'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Transition type'), findsOneWidget);
    expect(find.text('Transition start (milliseconds)'), findsOneWidget);
    expect(find.text('Crossfade curve override'), findsOneWidget);
    final transitionDuration = find.byWidgetPredicate(
      (widget) => widget is TextField &&
          widget.decoration?.labelText == 'Duration (milliseconds)',
    );
    await tester.enterText(transitionDuration, '7000');
    await tester.tap(find.text('Apply'));
    await tester.pump(const Duration(milliseconds: 500));
    expect((await repository.load(saved.id))!.transitions.single.durationMs, 7000);

    await tester.tap(find.byTooltip('Mix settings'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Mix settings'), findsOneWidget);
    expect(find.text('Sample rate'), findsOneWidget);
    expect(find.text('MP3 bitrate'), findsOneWidget);
    final targetDuration = find.byWidgetPredicate(
      (widget) => widget is TextField &&
          widget.decoration?.labelText == 'Target duration (minutes, optional)',
    );
    await tester.enterText(targetDuration, '5');
    await tester.tap(find.text('44.1 kHz'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('48 kHz').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Apply'));
    await tester.pump(const Duration(milliseconds: 500));
    final persistedSettings = (await repository.load(saved.id))!.settings;
    expect(persistedSettings.sampleRate, 48000);
    expect(persistedSettings.targetDurationMs, 300000);
  });
}
