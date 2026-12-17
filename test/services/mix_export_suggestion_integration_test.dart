import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/dj_session_coordinator.dart';
import 'package:resonate/services/mix_export_manifest.dart';
import 'package:resonate/services/mix_export_render_plan.dart';
import 'package:resonate/services/mix_export_timeline.dart';

Song _song(String id, int durationMs) => Song(
  id: id,
  title: 'Track $id',
  artist: 'Artist $id',
  album: 'Test Album',
  filePath: 'content://media/external/audio/media/$id',
  duration: Duration(milliseconds: durationMs),
  dateAdded: DateTime.utc(2026, 12, 17),
);

DjSessionTransition _transition({
  required String outgoing,
  required String incoming,
  required int outgoingStartMs,
  required int incomingStartMs,
}) => DjSessionTransition(
  outgoingSongId: outgoing,
  incomingSongId: incoming,
  plan: DjExecutionPlan(
    candidate: DjTransitionCandidate(
      kind: DjTransitionKind.phraseBlend,
      outgoingStartMs: outgoingStartMs,
      incomingStartMs: incomingStartMs,
      durationMs: 4000,
      score: 0.8,
      confidence: 0.8,
    ),
    steps: const [
      DjExecutionStep(action: 'crossfade', atMs: 0),
    ],
  ),
);

void main() {
  test('phrase-aligned candidate cues survive unchanged into the native render plan', () {
    final songs = [
      _song('phrase-out', 180000),
      _song('phrase-in', 180000),
    ];
    final suggestion = DjSuggestionMix(
      scope: DjSessionScope.library,
      scopeId: null,
      sourceSongs: songs,
      orderedSongs: songs,
      profiles: const {},
      transitions: [
        _transition(
          outgoing: 'phrase-out',
          incoming: 'phrase-in',
          outgoingStartMs: 172000,
          incomingStartMs: 16000,
        ),
      ],
      analysisCoverage: 1,
      usedDjArrangement: true,
      revision: 1,
    );

    final manifest = MixExportManifest.fromSuggestion(
      mix: suggestion,
      dspSettings: const {
        'version': 7,
        'masterEnabled': true,
        'eqEnabled': true,
        'preampDb': -2.0,
      },
      createdAt: DateTime.utc(2026, 12, 17),
    );
    final timeline = MixExportTimeline.build(manifest);
    final plan = MixExportRenderPlan.fromTimeline(
      manifest: manifest,
      timeline: timeline,
    ).toMap();

    expect(timeline.transitions.single.fallback, isFalse);
    expect(timeline.transitions.single.kind, 'phraseBlend');
    final nativeTracks = plan['tracks'] as List;
    final nativeTransition = (plan['transitions'] as List).single as Map;
    expect(plan['dspSettings'], manifest.dspSettings);
    expect((nativeTracks[1] as Map)['sourceStartFrame'],
        (16000 * 44100 / 1000).round());
    expect(nativeTransition['outgoingSourceStartFrame'],
        (172000 * 44100 / 1000).round());
    expect(nativeTransition['incomingSourceStartFrame'],
        (16000 * 44100 / 1000).round());
    expect(nativeTransition['durationFrames'],
        (4000 * 44100 / 1000).round());
  });

  test('export timeline honors planner extended crossfade duration', () {
    final songs = [
      _song('a', 180000),
      _song('b', 180000),
    ];
    final suggestion = DjSuggestionMix(
      scope: DjSessionScope.library,
      scopeId: null,
      sourceSongs: songs,
      orderedSongs: songs,
      profiles: const {},
      transitions: [
        DjSessionTransition(
          outgoingSongId: 'a',
          incomingSongId: 'b',
          plan: DjExecutionPlan(
            candidate: DjTransitionCandidate(
              kind: DjTransitionKind.phraseBlend,
              outgoingStartMs: 175000,
              incomingStartMs: 0,
              durationMs: 4000,
              score: 0.8,
              confidence: 0.8,
            ),
            steps: const [
              DjExecutionStep(action: 'prepare_incoming', atMs: 0, parameters: {'seekMs': 0}),
              DjExecutionStep(action: 'start_incoming', atMs: 0),
              DjExecutionStep(action: 'extend_crossfade', atMs: 0, parameters: {'durationMs': 5000}),
              DjExecutionStep(action: 'phrase_align', atMs: 0, parameters: {'kind': 'phraseBlend'}),
              DjExecutionStep(action: 'trigger_sfx', atMs: 2500, parameters: {'kind': 'phraseBlend', 'snapped': true}),
              DjExecutionStep(action: 'complete_transition', atMs: 5000),
            ],
          ),
        ),
      ],
      analysisCoverage: 1,
      usedDjArrangement: true,
      revision: 1,
    );

    final manifest = MixExportManifest.fromSuggestion(
      mix: suggestion,
      dspSettings: const {},
      createdAt: DateTime.utc(2026, 12, 17),
    );
    expect(manifest.transitions.single.durationMs, 5000);
    final timeline = MixExportTimeline.build(manifest);
    expect(timeline.transitions.single.durationFrames, (5000 * 44100 / 1000).round());
  });

  test('real suggestion mix reconciles a middle-track cue before native enqueue', () {
    final songs = [
      _song('a', 180000),
      _song('b', 180000),
      _song('c', 180000),
    ];
    final suggestion = DjSuggestionMix(
      scope: DjSessionScope.playlist,
      scopeId: 'playlist-test',
      sourceSongs: songs,
      orderedSongs: songs,
      profiles: const {},
      transitions: [
        _transition(
          outgoing: 'a',
          incoming: 'b',
          outgoingStartMs: 176000,
          incomingStartMs: 5000,
        ),
        _transition(
          outgoing: 'b',
          incoming: 'c',
          // The planner requests a rewind behind B's incoming overlap.
          outgoingStartMs: 1000,
          incomingStartMs: 0,
        ),
      ],
      analysisCoverage: 1,
      usedDjArrangement: true,
      revision: 1,
    );

    final manifest = MixExportManifest.fromSuggestion(
      mix: suggestion,
      dspSettings: const {},
      createdAt: DateTime.utc(2026, 12, 17),
    );
    final timeline = MixExportTimeline.build(manifest);
    final plan = MixExportRenderPlan.fromTimeline(
      manifest: manifest,
      timeline: timeline,
    ).toMap();

    expect(manifest.tracks.map((track) => track.sourceUri), [
      'content://media/external/audio/media/a',
      'content://media/external/audio/media/b',
      'content://media/external/audio/media/c',
    ]);
    expect(manifest.transitions[1].outgoingStartMs, 1000);
    expect(timeline.transitions[1].fallback, isTrue);
    expect(timeline.transitions[1].outputStartFrame,
        timeline.transitions[0].outputEndFrame);

    final nativeTracks = plan['tracks'] as List;
    final nativeTransitions = plan['transitions'] as List;
    expect((nativeTracks[1] as Map)['sourceStartFrame'],
        (5000 * 44100 / 1000).round());
    expect((nativeTransitions[1] as Map)['outgoingSourceStartFrame'],
        (9000 * 44100 / 1000).round());
    expect((nativeTransitions[1] as Map)['incomingSourceStartFrame'], 0);
  });
}
