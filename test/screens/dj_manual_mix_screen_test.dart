import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonate/models/mix_project.dart';
import 'package:resonate/screens/dj_manual_mix_screen.dart';

void main() {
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

  testWidgets('manual screen exposes authoring actions and opening/closing roles', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DjManualMixScreen(
          project: project(),
          availableSongs: const [],
        ),
      ),
    );
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );

    expect(find.text('Track A'), findsOneWidget);
    expect(find.textContaining('Opening •'), findsOneWidget);
    expect(find.textContaining('Closing •'), findsOneWidget);
    expect(find.byTooltip('Mix settings'), findsOneWidget);

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    expect(find.text('Replace / relink source'), findsOneWidget);
    expect(find.text('Exclude from mix'), findsOneWidget);
    expect(find.text('Gain and playback rate'), findsOneWidget);
    expect(find.text('Source cue in / out'), findsOneWidget);
    expect(find.text('Transition settings'), findsOneWidget);
    expect(find.text('Transition sound effects'), findsOneWidget);

    await tester.tap(find.text('Exclude from mix'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    expect(find.text('Track A (excluded)'), findsOneWidget);
    expect(find.textContaining('1 included'), findsOneWidget);
    final exportButton = tester.widget<IconButton>(
      find.byTooltip('Export mix to MP3'),
    );
    expect(exportButton.onPressed, isNull);
  });

  testWidgets('manual screen applies occurrence gain, rate and source cue edits', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DjManualMixScreen(
          project: project(),
          availableSongs: const [],
        ),
      ),
    );
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    await tester.tap(find.text('Gain and playback rate'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    final gainField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Gain (dB)',
    );
    final rateField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Playback rate (×)',
    );
    await tester.enterText(gainField, '-3');
    await tester.enterText(rateField, '1.25');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    await tester.tap(find.text('Gain and playback rate'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    expect(tester.widget<TextField>(gainField).controller!.text, '-3.0');
    expect(tester.widget<TextField>(rateField).controller!.text, '1.25');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    await tester.tap(find.text('Source cue in / out'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    final cueInField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Cue in (M:SS)',
    );
    final cueOutField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == 'Cue out (M:SS)',
    );
    await tester.enterText(cueInField, '0:10');
    await tester.enterText(cueOutField, '2:30');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    await tester.tap(find.text('Source cue in / out'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      timeout: const Duration(seconds: 2),
    );
    expect(tester.widget<TextField>(cueInField).controller!.text, '0:10');
    expect(tester.widget<TextField>(cueOutField).controller!.text, '2:30');
  });
}
