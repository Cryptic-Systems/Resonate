import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/mix_project.dart';
import 'package:resonate/services/mix_execution_plan.dart';
import 'package:resonate/services/mix_export_render_plan.dart';

void main() {
  final created = DateTime.utc(2026, 12, 19);

  MixProject project({
    List<MixProjectTrack>? tracks,
    List<MixProjectTransition>? transitions,
    MixProjectSettings settings = const MixProjectSettings(),
  }) => MixProject(
    id: 'project-1',
    name: 'Test mix',
    createdAt: created,
    rendererVersion: 'renderer-test',
    tracks: tracks ?? [
      MixProjectTrack(id: 'a', songId: 'song-a', title: 'A', artist: 'Artist', album: 'Album', durationMs: 120000),
      MixProjectTrack(id: 'b', songId: 'song-b', title: 'B', artist: 'Artist', album: 'Album', durationMs: 100000),
    ],
    transitions: transitions ?? [
      MixProjectTransition(id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b', kind: DjTransitionKind.phraseBlend, durationMs: 8000),
    ],
    settings: settings,
  );

  const compiler = MixExecutionPlanCompiler();

  test('compiles cues, playback rate and overlap into deterministic timeline', () {
    final plan = compiler.compile(project(
      tracks: [
        MixProjectTrack(id: 'a', songId: 'song-a', title: 'A', artist: '', album: '', durationMs: 120000, cueInMs: 1000, cueOutMs: 111000),
        MixProjectTrack(id: 'b', songId: 'song-b', title: 'B', artist: '', album: '', durationMs: 100000, cueInMs: 2000, playbackRate: 2),
      ],
    ));

    expect(plan.isValid, isTrue);
    expect(plan.tracks[0].outputStartMs, 0);
    expect(plan.tracks[0].outputDurationMs, 110000);
    expect(plan.tracks[1].outputStartMs, 102000);
    expect(plan.tracks[1].outputDurationMs, 49000);
    expect(plan.transitions.single.startMs, 102000);
    expect(plan.transitions.single.durationMs, 8000);
    expect(plan.totalDurationMs, 151000);
    expect(plan.transitions.single.kind, DjTransitionKind.phraseBlend);
  });

  test('carries authored SFX cue identity, offset, gain and enabled state', () {
    final plan = compiler.compile(project(
      transitions: [
        MixProjectTransition(
          id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b',
          durationMs: 8000,
          sfxCues: const [
            MixProjectSfxCue(
              assetId: 'whooshes-whoosh-medium-medium-f044a68bb4',
              offsetMs: 2400,
              gain: 0.055,
              fadeInMs: 120,
              fadeOutMs: 180,
            ),
            MixProjectSfxCue(
              assetId: 'impacts-impact-heavy-firm-c819342771',
              offsetMs: 5200,
              gain: 0.04,
              enabled: false,
            ),
          ],
        ),
      ],
    ));

    final cues = plan.transitions.single.sfxCues;
    expect(cues, hasLength(2));
    expect(cues.first.assetId, 'whooshes-whoosh-medium-medium-f044a68bb4');
    expect(cues.first.offsetMs, 2400);
    expect(cues.first.outputTimeMs(plan.transitions.single.startMs),
        plan.transitions.single.startMs + 2400);
    expect(cues.first.gain, 0.055);
    expect(cues.first.fadeInMs, 120);
    expect(cues.first.fadeOutMs, 180);
    expect(cues.first.enabled, isTrue);
    expect(cues.last.enabled, isFalse);
    final serialized = plan.toJson()['transitions'] as List;
    final serializedCues = (serialized.single as Map)['sfxCues'] as List;
    expect(serializedCues, hasLength(2));
    expect((serializedCues.first as Map)['fadeInMs'], 120);
    expect((serializedCues.first as Map)['fadeOutMs'], 180);
  });

  test('exports manual SFX fade envelopes to the native render plan', () {
    final executionPlan = compiler.compile(project(
      transitions: [
        MixProjectTransition(
          id: 'ab',
          outgoingTrackId: 'a',
          incomingTrackId: 'b',
          kind: DjTransitionKind.safeCrossfade,
          durationMs: 8000,
          sfxCues: const [
            MixProjectSfxCue(
              assetId: 'whooshes-whoosh-medium-medium-f044a68bb4',
              offsetMs: 1000,
              gain: 0.06,
              fadeInMs: 120,
              fadeOutMs: 180,
            ),
          ],
        ),
      ],
    ));
    expect(executionPlan.canRender, isTrue);
    final renderPlan = MixExportRenderPlan.fromExecutionPlan(
      executionPlan: executionPlan,
      sourceUrisBySongId: const {
        'song-a': 'content://media/external/audio/media/1',
        'song-b': 'content://media/external/audio/media/2',
      },
      dspSettings: const {},
    );
    final renderJson = jsonDecode(renderPlan.toJson()) as Map;
    final transitions = renderJson['transitions'] as List;
    final cues = (transitions.single as Map)['sfxCues'] as List;
    final cue = cues.single as Map;
    expect(cue['fadeInMs'], 120);
    expect(cue['fadeOutMs'], 180);
  });

  test('does not carry SFX from a stale transition across excluded-track adjacency', () {
    final plan = compiler.compile(project(
      tracks: [
        MixProjectTrack(id: 'a', songId: 'song-a', title: 'A', artist: '', album: '', durationMs: 120000),
        MixProjectTrack(id: 'b', songId: 'song-b', title: 'B', artist: '', album: '', durationMs: 100000, included: false),
        MixProjectTrack(id: 'c', songId: 'song-c', title: 'C', artist: '', album: '', durationMs: 90000),
      ],
      transitions: [
        MixProjectTransition(
          id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b',
          durationMs: 6000,
          sfxCues: const [MixProjectSfxCue(assetId: 'whoosh-test')],
        ),
        MixProjectTransition(id: 'bc', outgoingTrackId: 'b', incomingTrackId: 'c', durationMs: 6000),
      ],
    ));
    expect(plan.transitions.single.fallback, isTrue);
    expect(plan.transitions.single.sfxCues, isEmpty);
  });

  test('blocks a positive timeline offset on the first included track', () {
    final plan = compiler.compile(project(
      tracks: [
        MixProjectTrack(
          id: 'a', songId: 'song-a', title: 'A', artist: '', album: '',
          durationMs: 120000, timelineStartMs: 1000,
        ),
        MixProjectTrack(
          id: 'b', songId: 'song-b', title: 'B', artist: '', album: '',
          durationMs: 100000,
        ),
      ],
    ));

    expect(plan.isValid, isFalse);
    expect(plan.canRender, isFalse);
    expect(plan.issues.any(
      (issue) => issue.code == 'unsupported_initial_track_offset' &&
          issue.trackId == 'a',
    ), isTrue);
  });

  test('preserves explicit incoming timeline placement', () {
    final plan = compiler.compile(project(
      tracks: [
        MixProjectTrack(id: 'a', songId: 'song-a', title: 'A', artist: '', album: '', durationMs: 120000),
        MixProjectTrack(id: 'b', songId: 'song-b', title: 'B', artist: '', album: '', durationMs: 100000, timelineStartMs: 90000),
      ],
    ));
    expect(plan.tracks[1].outputStartMs, 90000);
    expect(plan.transitions.single.startMs, 90000);
    expect(plan.isValid, isTrue);
  });

  test('excluded track does not silently retain a stale transition', () {
    final plan = compiler.compile(project(
      tracks: [
        MixProjectTrack(id: 'a', songId: 'song-a', title: 'A', artist: '', album: '', durationMs: 120000),
        MixProjectTrack(id: 'b', songId: 'song-b', title: 'B', artist: '', album: '', durationMs: 100000, included: false),
        MixProjectTrack(id: 'c', songId: 'song-c', title: 'C', artist: '', album: '', durationMs: 90000),
      ],
      transitions: [
        MixProjectTransition(id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b', durationMs: 6000),
        MixProjectTransition(id: 'bc', outgoingTrackId: 'b', incomingTrackId: 'c', durationMs: 6000),
      ],
    ));
    expect(plan.tracks.map((track) => track.occurrenceId), ['a', 'c']);
    expect(plan.transitions.single.fallback, isTrue);
    expect(plan.transitions.single.fallbackReason, 'excluded_track_created_new_adjacency');
    expect(plan.transitions.single.kind, DjTransitionKind.safeCrossfade);
  });

  test('reports an overlap that exceeds the outgoing source window', () {
    final plan = compiler.compile(project(
      tracks: [
        MixProjectTrack(id: 'a', songId: 'song-a', title: 'A', artist: '', album: '', durationMs: 120000, cueOutMs: 10000),
        MixProjectTrack(id: 'b', songId: 'song-b', title: 'B', artist: '', album: '', durationMs: 100000),
      ],
      transitions: [
        MixProjectTransition(id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b', durationMs: 15000),
      ],
    ));
    expect(plan.isValid, isFalse);
    expect(plan.issues.any((issue) => issue.code == 'transition_exceeds_outgoing_window'), isTrue);
  });

  test('empty draft remains inspectable but is not renderable', () {
    final plan = compiler.compile(project(tracks: [], transitions: []));
    expect(plan.tracks, isEmpty);
    expect(plan.canRender, isFalse);
    expect(plan.issues.single.code, 'no_included_tracks');
  });

  test('serializes a deterministic immutable plan with project revision', () {
    final plan = compiler.compile(project());
    final decoded = plan.toJson();
    expect(decoded['projectRevision'], 1);
    expect(decoded['rendererVersion'], 'renderer-test');
    expect(decoded['settings'], isA<Map>());
    expect((decoded['settings'] as Map)['beatMatch'], isFalse);
    expect(decoded['tracks'], hasLength(2));
    expect(plan.toJsonString(), contains('"projectId":"project-1"'));
  });

  test('rejects consecutive transition windows that would require triple overlap', () {
    final plan = compiler.compile(project(
      tracks: [
        MixProjectTrack(id: 'a', songId: 'song-a', title: 'A', artist: '', album: '', durationMs: 120000),
        MixProjectTrack(id: 'b', songId: 'song-b', title: 'B', artist: '', album: '', durationMs: 120000),
        MixProjectTrack(id: 'c', songId: 'song-c', title: 'C', artist: '', album: '', durationMs: 120000),
      ],
      transitions: [
        MixProjectTransition(id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b', durationMs: 80000),
        MixProjectTransition(id: 'bc', outgoingTrackId: 'b', incomingTrackId: 'c', durationMs: 80000),
      ],
    ));
    expect(plan.isValid, isFalse);
    expect(plan.issues.any((issue) => issue.code == 'transition_windows_overlap'), isTrue);
  });

  test('uses global transition duration when transition duration is zero', () {
    final plan = compiler.compile(project(
      transitions: [
        MixProjectTransition(id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b', durationMs: 0),
      ],
      settings: const MixProjectSettings(transitionDurationMs: 4000),
    ));
    expect(plan.transitions.single.durationMs, 4000);
  });
  test('blocks a zero-duration transition when the global duration is zero', () {
    final plan = compiler.compile(project(
      transitions: [
        MixProjectTransition(
          id: 'ab',
          outgoingTrackId: 'a',
          incomingTrackId: 'b',
          durationMs: 0,
        ),
      ],
      settings: const MixProjectSettings(transitionDurationMs: 0),
    ));

    expect(plan.isValid, isFalse);
    expect(plan.canRender, isFalse);
    expect(
      plan.issues.any(
        (issue) => issue.code == 'unsupported_zero_duration_transition' &&
            issue.transitionId == 'ab',
      ),
      isTrue,
    );
  });


  test('rejects duplicate transitions for the same track occurrence pair', () {
    expect(
      () => project(
        transitions: [
          MixProjectTransition(
            id: 'ab-primary',
            outgoingTrackId: 'a',
            incomingTrackId: 'b',
            durationMs: 6000,
          ),
          MixProjectTransition(
            id: 'ab-secondary',
            outgoingTrackId: 'a',
            incomingTrackId: 'b',
            durationMs: 9000,
          ),
        ],
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('restored project compiles to identical execution-plan JSON', () {
    final original = project(
      tracks: [
        MixProjectTrack(
          id: 'a',
          songId: 'song-a',
          title: 'A',
          artist: 'Artist A',
          album: 'Album A',
          durationMs: 120000,
          cueInMs: 750,
          cueOutMs: 118000,
          gainDb: -2.5,
          sourceFingerprint: 'fingerprint-a',
        ),
        MixProjectTrack(
          id: 'b',
          songId: 'song-b',
          title: 'B',
          artist: 'Artist B',
          album: 'Album B',
          durationMs: 100000,
          cueInMs: 1200,
          playbackRate: 1.05,
        ),
      ],
      transitions: [
        MixProjectTransition(
          id: 'ab',
          outgoingTrackId: 'a',
          incomingTrackId: 'b',
          kind: DjTransitionKind.phraseBlend,
          durationMs: 7000,
          sfxCues: const [
            MixProjectSfxCue(
              assetId: 'whooshes-whoosh-medium-medium-f044a68bb4',
              offsetMs: 1800,
              gain: 0.05,
              fadeInMs: 100,
              fadeOutMs: 220,
            ),
          ],
        ),
      ],
      settings: const MixProjectSettings(
        transitionDurationMs: 7000,
        beatMatch: true,
        phraseAlign: true,
        crossfadeCurve: 'ease_in_out',
      ),
    );
    final restored = MixProject.fromJson(original.toJson());

    expect(
      compiler.compile(restored).toJsonString(),
      compiler.compile(original).toJsonString(),
    );
  });

}
