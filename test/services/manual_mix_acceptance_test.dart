import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/mix_project.dart';
import 'package:resonate/services/manual_mix_project_builder.dart';
import 'package:resonate/services/mix_execution_plan.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 21);
  const builder = ManualMixProjectBuilder();
  const compiler = MixExecutionPlanCompiler();

  test('manual arrangement survives save/reopen and compiles included occurrences safely', () {
    final tracks = [
      MixProjectTrack(
        id: 'occ-a',
        songId: 'song-a',
        title: 'Track A',
        artist: 'Artist A',
        album: 'Album A',
        durationMs: 120000,
        cueInMs: 1000,
        cueOutMs: 30000,
        gainDb: -2.5,
        included: true,
        locked: true,
      ),
      MixProjectTrack(
        id: 'occ-b',
        songId: 'song-b',
        title: 'Track B',
        artist: 'Artist B',
        album: 'Album B',
        durationMs: 110000,
        included: false,
        playbackRate: 1.1,
      ),
      MixProjectTrack(
        id: 'occ-c',
        songId: 'song-c',
        title: 'Track C',
        artist: 'Artist C',
        album: 'Album C',
        durationMs: 120000,
        playbackRate: 1.05,
      ),
    ];
    final existing = MixProject(
      id: 'manual-acceptance',
      name: 'Acceptance mix',
      createdAt: createdAt,
      rendererVersion: 'test-renderer',
      tracks: tracks,
      transitions: [
        MixProjectTransition(
          id: 'transition-ab',
          outgoingTrackId: 'occ-a',
          incomingTrackId: 'occ-b',
          kind: DjTransitionKind.beatBlend,
          durationMs: 3000,
          locked: true,
          overrides: const {'crossfadeCurve': 'ease_in'},
          sfxCues: const [
            MixProjectSfxCue(
              assetId: 'whooshes-whoosh-medium-medium-f044a68bb4',
              offsetMs: 500,
            ),
          ],
        ),
        MixProjectTransition(
          id: 'transition-bc',
          outgoingTrackId: 'occ-b',
          incomingTrackId: 'occ-c',
          kind: DjTransitionKind.safeCrossfade,
          durationMs: 3000,
        ),
      ],
      settings: const MixProjectSettings(
        transitionDurationMs: 3000,
        sampleRate: 48000,
        bitrateKbps: 256,
        crossfadeCurve: 'ease_in_out',
      ),
    );

    final edited = builder.build(
      id: 'unused-new-id',
      name: 'Acceptance mix',
      createdAt: createdAt,
      modifiedAt: createdAt.add(const Duration(minutes: 1)),
      tracks: tracks,
      existing: existing,
      newTransitionId: () => 'unused-transition',
    );
    final reopened = MixProject.fromJson(edited.toJson());

    expect(reopened.tracks.map((track) => track.id), ['occ-a', 'occ-b', 'occ-c']);
    expect(reopened.tracks[0].locked, isTrue);
    expect(reopened.tracks[0].cueInMs, 1000);
    expect(reopened.tracks[0].cueOutMs, 30000);
    expect(reopened.tracks[0].gainDb, -2.5);
    expect(reopened.tracks[1].included, isFalse);
    expect(reopened.tracks[1].playbackRate, 1.1);
    expect(reopened.settings.sampleRate, 48000);
    expect(reopened.settings.bitrateKbps, 256);
    expect(reopened.transitions.first.kind, DjTransitionKind.beatBlend);
    expect(reopened.transitions.first.locked, isTrue);
    expect(reopened.transitions.first.overrides['crossfadeCurve'], 'ease_in');
    expect(reopened.transitions.first.sfxCues, hasLength(1));

    final plan = compiler.compile(reopened);
    expect(plan.canRender, isTrue);
    expect(plan.tracks.map((track) => track.occurrenceId), ['occ-a', 'occ-c']);
    expect(plan.transitions.single.fallback, isTrue);
    expect(plan.transitions.single.fallbackReason, 'excluded_track_created_new_adjacency');
    expect(plan.transitions.single.sfxCues, isEmpty);
  });
}
