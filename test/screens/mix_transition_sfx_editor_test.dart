import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/dj_sfx_asset_catalog.dart';
import 'package:resonate/models/mix_project.dart';
import 'package:resonate/screens/mix_transition_sfx_editor.dart';

final _assets = <DjSfxAsset>[
  DjSfxAsset(
    id: 'whooshes-whoosh-fast-hard-0123456789',
    name: 'Whoosh',
    category: 'whooshes',
    usage: 'dj',
    path: 'assets/sfx/catalog/whooshes/whooshes-whoosh-fast-hard-0123456789.wav',
    sha256: 'a' * 64,
    sizeBytes: 4096,
    durationMs: 1000,
    sampleRate: 48000,
    channels: 2,
    bitsPerSample: 24,
  ),
  DjSfxAsset(
    id: 'impacts-impact-heavy-firm-012345678a',
    name: 'Impact',
    category: 'impacts',
    usage: 'dj',
    path: 'assets/sfx/catalog/impacts/impacts-impact-heavy-firm-012345678a.wav',
    sha256: 'b' * 64,
    sizeBytes: 4096,
    durationMs: 1000,
    sampleRate: 48000,
    channels: 2,
    bitsPerSample: 24,
  ),
];

Future<void> _openEditor(
  WidgetTester tester, {
  List<MixProjectSfxCue> initialCues = const [],
  required ValueChanged<List<MixProjectSfxCue>?> onSaved,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async {
            final result = await showDialog<List<MixProjectSfxCue>>(
              context: context,
              builder: (_) => MixTransitionSfxEditor(
                assets: _assets,
                durationMs: 6000,
                initialCues: initialCues,
              ),
            );
            onSaved(result);
          },
          child: const Text('Open editor'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Open editor'));
  await tester.pumpAndSettle();
}

void main() {
  test('manual audition applies the same linear fade envelope as offline export', () {
    expect(
      mixSfxCueFadeEnvelope(
        elapsedMs: 0, durationMs: 1000, fadeInMs: 100, fadeOutMs: 200,
      ),
      0,
    );
    expect(
      mixSfxCueFadeEnvelope(
        elapsedMs: 50, durationMs: 1000, fadeInMs: 100, fadeOutMs: 200,
      ),
      closeTo(0.5, 0.0001),
    );
    expect(
      mixSfxCueFadeEnvelope(
        elapsedMs: 100, durationMs: 1000, fadeInMs: 100, fadeOutMs: 200,
      ),
      1,
    );
    expect(
      mixSfxCueFadeEnvelope(
        elapsedMs: 900, durationMs: 1000, fadeInMs: 100, fadeOutMs: 200,
      ),
      closeTo(0.5, 0.0001),
    );
    expect(
      mixSfxCueFadeEnvelope(
        elapsedMs: 1000, durationMs: 1000, fadeInMs: 100, fadeOutMs: 200,
      ),
      0,
    );
  });

  testWidgets('adds cues up to the four-cue transition limit', (tester) async {
    List<MixProjectSfxCue>? result;
    await _openEditor(tester, onSaved: (value) => result = value);
    expect(find.text('Fade in'), findsOneWidget);
    expect(find.text('Fade out'), findsOneWidget);
    await tester.tap(find.text('Add sound'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add sound'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add sound'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add sound'));
    await tester.pumpAndSettle();

    final addButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Add sound'),
    );
    expect(addButton.onPressed, isNull);
    await tester.tap(find.text('Save cues'));
    await tester.pumpAndSettle();
    expect(result, hasLength(4));
  });

  testWidgets('persists selected catalogue asset and enabled state', (tester) async {
    List<MixProjectSfxCue>? result;
    await _openEditor(
      tester,
      onSaved: (value) => result = value,
      initialCues: const [
        MixProjectSfxCue(
          assetId: 'whooshes-whoosh-fast-hard-0123456789',
          offsetMs: 250,
          gain: 0.06,
          fadeInMs: 100,
          fadeOutMs: 200,
        ),
      ],
    );
    await tester.tap(find.text('whooshes').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('impacts').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save cues'));
    await tester.pumpAndSettle();

    expect(result, hasLength(1));
    expect(result!.single.assetId, _assets.last.id);
    expect(result!.single.offsetMs, 250);
    expect(result!.single.gain, 0.06);
    expect(result!.single.fadeInMs, 100);
    expect(result!.single.fadeOutMs, 200);
    expect(result!.single.enabled, isFalse);
  });
}
