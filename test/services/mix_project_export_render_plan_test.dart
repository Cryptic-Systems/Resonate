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
    id: 'project-export',
    name: 'Export bridge test',
    createdAt: created,
    rendererVersion: 'renderer-test',
    tracks: tracks ?? [
      MixProjectTrack(
        id: 'occurrence-a',
        songId: 'song-a',
        title: 'A',
        artist: 'Artist A',
        album: 'Album',
        durationMs: 120000,
      ),
      MixProjectTrack(
        id: 'occurrence-b',
        songId: 'song-b',
        title: 'B',
        artist: 'Artist B',
        album: 'Album',
        durationMs: 100000,
      ),
    ],
    settings: settings,
    transitions: transitions ?? [
      MixProjectTransition(
        id: 'transition-ab',
        outgoingTrackId: 'occurrence-a',
        incomingTrackId: 'occurrence-b',
        kind: DjTransitionKind.safeCrossfade,
        durationMs: 6000,
        sfxCues: const [
          MixProjectSfxCue(
            assetId: 'whooshes-whoosh-medium-medium-f044a68bb4',
            offsetMs: 0,
            gain: 0.055,
          ),
          MixProjectSfxCue(
            assetId: 'impacts-impact-heavy-firm-c819342771',
            offsetMs: 2000,
            gain: 0.04,
            enabled: false,
          ),
        ],
      ),
    ],
  );

  const compiler = MixExecutionPlanCompiler();
  const dspSettings = <String, Object?>{'masterEnabled': true};

  test('compiles saved project cues into occurrence-addressed native render data', () {
    final execution = compiler.compile(project());
    final renderPlan = MixExportRenderPlan.fromExecutionPlan(
      executionPlan: execution,
      sourceUrisBySongId: const {
        'song-a': 'content://media/song-a',
        'song-b': '/music/song-b.mp3',
      },
      dspSettings: dspSettings,
    );
    final json = renderPlan.toMap();
    expect(json['projectId'], 'project-export');
    expect(json['projectRevision'], execution.projectRevision);
    expect(json['rendererVersion'], 'renderer-test');
    final tracks = json['tracks'] as List;
    final transitions = json['transitions'] as List;
    expect((tracks[0] as Map)['songId'], 'occurrence-a');
    expect((tracks[1] as Map)['songId'], 'occurrence-b');
    expect((tracks[1] as Map)['sourceUri'], 'file:///music/song-b.mp3');

    final transition = transitions.single as Map;
    final cues = transition['sfxCues'] as List;
    expect(cues, hasLength(1));
    final cue = cues.single as Map;
    expect(cue['assetId'], 'whooshes-whoosh-medium-medium-f044a68bb4');
    expect(cue['assetPath'],
        'assets/sfx/catalog/whooshes/whooshes-whoosh-medium-medium-f044a68bb4.wav');
    expect(cue['outputFrame'], transition['outputStartFrame']);
    expect(cue['gain'], 0.055);
    expect(json['dspSettings'], dspSettings);
    expect(renderPlan.totalFrames, greaterThan(0));
  });

  test('uses the persisted global crossfade curve in native transition plans', () {
    final execution = compiler.compile(project(
      settings: const MixProjectSettings(crossfadeCurve: 'ease_out'),
    ));
    final renderPlan = MixExportRenderPlan.fromExecutionPlan(
      executionPlan: execution,
      sourceUrisBySongId: const {
        'song-a': 'content://media/song-a',
        'song-b': 'content://media/song-b',
      },
      dspSettings: dspSettings,
    );

    final transition = (renderPlan.toMap()['transitions'] as List).single as Map;
    expect(transition['crossfadeCurve'], 'ease_out');
  });

  test('supports repeated library songs through unique occurrence IDs', () {
    final execution = compiler.compile(project(
      tracks: [
        MixProjectTrack(
          id: 'first-use',
          songId: 'same-song',
          title: 'Same',
          artist: 'Artist',
          album: 'Album',
          durationMs: 120000,
        ),
        MixProjectTrack(
          id: 'second-use',
          songId: 'same-song',
          title: 'Same again',
          artist: 'Artist',
          album: 'Album',
          durationMs: 100000,
        ),
      ],
      transitions: [
        MixProjectTransition(
          id: 'repeat-transition',
          outgoingTrackId: 'first-use',
          incomingTrackId: 'second-use',
          durationMs: 6000,
        ),
      ],
    ));
    final renderPlan = MixExportRenderPlan.fromExecutionPlan(
      executionPlan: execution,
      sourceUrisBySongId: const {'same-song': 'content://media/same-song'},
      dspSettings: dspSettings,
    );
    final tracks = renderPlan.toMap()['tracks'] as List;
    expect(tracks.map((row) => (row as Map)['songId']),
        ['first-use', 'second-use']);
  });

  test('compiles middle-track source windows and both adjacent transitions', () {
    final execution = compiler.compile(project(
      tracks: [
        MixProjectTrack(
          id: 'a',
          songId: 'song-a',
          title: 'A',
          artist: 'Artist A',
          album: 'Album',
          durationMs: 120000,
        ),
        MixProjectTrack(
          id: 'b',
          songId: 'song-b',
          title: 'B',
          artist: 'Artist B',
          album: 'Album',
          durationMs: 120000,
          cueInMs: 2000,
        ),
        MixProjectTrack(
          id: 'c',
          songId: 'song-c',
          title: 'C',
          artist: 'Artist C',
          album: 'Album',
          durationMs: 120000,
          cueInMs: 3000,
        ),
      ],
      transitions: [
        MixProjectTransition(
          id: 'ab',
          outgoingTrackId: 'a',
          incomingTrackId: 'b',
          durationMs: 6000,
        ),
        MixProjectTransition(
          id: 'bc',
          outgoingTrackId: 'b',
          incomingTrackId: 'c',
          durationMs: 6000,
        ),
      ],
    ));
    final renderPlan = MixExportRenderPlan.fromExecutionPlan(
      executionPlan: execution,
      sourceUrisBySongId: const {
        'song-a': 'content://media/song-a',
        'song-b': 'content://media/song-b',
        'song-c': 'content://media/song-c',
      },
      dspSettings: dspSettings,
    );
    final json = renderPlan.toMap();
    final tracks = json['tracks'] as List;
    final transitions = json['transitions'] as List;
    final middleTrack = tracks[1] as Map;
    final secondTransition = transitions[1] as Map;

    expect(middleTrack['sourceStartFrame'], (2000 * 44100 / 1000).round());
    expect(secondTransition['outgoingSourceStartFrame'],
        (114000 * 44100 / 1000).round());
    expect(secondTransition['outputStartFrame'],
        (226000 * 44100 / 1000).round());
    expect(json['totalFrames'], ((226000 + 120000 - 3000) * 44100 / 1000).round());
  });

  test('rejects an unverified saved source fingerprint', () {
    final execution = compiler.compile(project(
      tracks: [
        MixProjectTrack(
          id: 'occurrence-a',
          songId: 'song-a',
          title: 'A',
          artist: 'Artist A',
          album: 'Album',
          durationMs: 120000,
          sourceFingerprint: 'sha256:original-source',
        ),
        MixProjectTrack(
          id: 'occurrence-b',
          songId: 'song-b',
          title: 'B',
          artist: 'Artist B',
          album: 'Album',
          durationMs: 100000,
        ),
      ],
    ));
    expect(
      () => MixExportRenderPlan.fromExecutionPlan(
        executionPlan: execution,
        sourceUrisBySongId: const {
          'song-a': 'content://media/song-a',
          'song-b': 'content://media/song-b',
        },
        dspSettings: dspSettings,
      ),
      throwsFormatException,
    );
  });

  test('allows a source cue-in on the first track while keeping timeline origin at zero', () {
    final execution = compiler.compile(project(
      tracks: [
        MixProjectTrack(
          id: 'occurrence-a',
          songId: 'song-a',
          title: 'A',
          artist: 'Artist A',
          album: 'Album',
          durationMs: 120000,
          cueInMs: 2000,
        ),
        MixProjectTrack(
          id: 'occurrence-b',
          songId: 'song-b',
          title: 'B',
          artist: 'Artist B',
          album: 'Album',
          durationMs: 100000,
        ),
      ],
    ));
    final renderPlan = MixExportRenderPlan.fromExecutionPlan(
      executionPlan: execution,
      sourceUrisBySongId: const {
        'song-a': 'content://media/song-a',
        'song-b': 'content://media/song-b',
      },
      dspSettings: dspSettings,
    );
    final firstTrack = (renderPlan.toMap()['tracks'] as List).first as Map;
    expect(firstTrack['sourceStartFrame'], (2000 * 44100 / 1000).round());
    expect(firstTrack['outputStartFrame'], 0);
  });

  test('rejects a project whose first track does not start at output zero', () {
    final execution = compiler.compile(project(
      tracks: [
        MixProjectTrack(
          id: 'occurrence-a',
          songId: 'song-a',
          title: 'A',
          artist: 'Artist A',
          album: 'Album',
          durationMs: 120000,
          timelineStartMs: 1000,
        ),
        MixProjectTrack(
          id: 'occurrence-b',
          songId: 'song-b',
          title: 'B',
          artist: 'Artist B',
          album: 'Album',
          durationMs: 100000,
        ),
      ],
    ));
    expect(execution.isValid, isFalse);
    expect(execution.canRender, isFalse);
    expect(execution.issues.any(
      (issue) => issue.code == 'unsupported_initial_track_offset',
    ), isTrue);
    expect(
      () => MixExportRenderPlan.fromExecutionPlan(
        executionPlan: execution,
        sourceUrisBySongId: const {
          'song-a': 'content://media/song-a',
          'song-b': 'content://media/song-b',
        },
        dspSettings: dspSettings,
      ),
      throwsFormatException,
    );
  });

  test('rejects missing source resolution before native enqueue', () {
    final execution = compiler.compile(project());
    expect(
      () => MixExportRenderPlan.fromExecutionPlan(
        executionPlan: execution,
        sourceUrisBySongId: const {'song-a': 'content://media/song-a'},
        dspSettings: dspSettings,
      ),
      throwsFormatException,
    );
  });

  test('rejects transition strategies not implemented by the offline renderer', () {
    final execution = compiler.compile(project(
      transitions: [
        MixProjectTransition(
          id: 'transition-ab',
          outgoingTrackId: 'occurrence-a',
          incomingTrackId: 'occurrence-b',
          kind: DjTransitionKind.phraseBlend,
          durationMs: 6000,
        ),
      ],
    ));
    expect(
      () => MixExportRenderPlan.fromExecutionPlan(
        executionPlan: execution,
        sourceUrisBySongId: const {
          'song-a': 'content://media/song-a',
          'song-b': 'content://media/song-b',
        },
        dspSettings: dspSettings,
      ),
      throwsFormatException,
    );
  });

  test('rejects per-track gain edits not implemented by the offline renderer', () {
    final execution = compiler.compile(project(
      tracks: [
        MixProjectTrack(
          id: 'occurrence-a',
          songId: 'song-a',
          title: 'A',
          artist: 'Artist A',
          album: 'Album',
          durationMs: 120000,
          gainDb: -3,
        ),
        MixProjectTrack(
          id: 'occurrence-b',
          songId: 'song-b',
          title: 'B',
          artist: 'Artist B',
          album: 'Album',
          durationMs: 100000,
        ),
      ],
    ));
    expect(
      () => MixExportRenderPlan.fromExecutionPlan(
        executionPlan: execution,
        sourceUrisBySongId: const {
          'song-a': 'content://media/song-a',
          'song-b': 'content://media/song-b',
        },
        dspSettings: dspSettings,
      ),
      throwsFormatException,
    );
  });

  test('rejects playback-rate edits not supported by the offline renderer', () {
    final execution = compiler.compile(project(
      tracks: [
        MixProjectTrack(
          id: 'occurrence-a',
          songId: 'song-a',
          title: 'A',
          artist: 'Artist A',
          album: 'Album',
          durationMs: 120000,
        ),
        MixProjectTrack(
          id: 'occurrence-b',
          songId: 'song-b',
          title: 'B',
          artist: 'Artist B',
          album: 'Album',
          durationMs: 100000,
          playbackRate: 1.1,
        ),
      ],
    ));
    expect(
      () => MixExportRenderPlan.fromExecutionPlan(
        executionPlan: execution,
        sourceUrisBySongId: const {
          'song-a': 'content://media/song-a',
          'song-b': 'content://media/song-b',
        },
        dspSettings: dspSettings,
      ),
      throwsFormatException,
    );
  });
}