import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/mix_project.dart';
import 'package:resonate/services/manual_mix_project_builder.dart';

void main() {
  const builder = ManualMixProjectBuilder();
  final createdAt = DateTime.utc(2026, 12, 19, 8);

  MixProjectTrack track(String id, String songId) => MixProjectTrack(
    id: id,
    songId: songId,
    title: 'Track $songId',
    artist: 'Artist',
    album: 'Album',
    durationMs: 180000,
  );

  test('builds manual projects with occurrence identity and ordered transitions', () {
    var transitionSequence = 0;
    final project = builder.build(
      id: 'manual-1',
      name: 'My first manual mix',
      createdAt: createdAt,
      modifiedAt: createdAt,
      tracks: [track('occ-1', 'song-a'), track('occ-2', 'song-a'), track('occ-3', 'song-b')],
      newTransitionId: () => 'transition-${transitionSequence++}',
    );

    expect(project.creationMode, MixCreationMode.manual);
    expect(project.tracks.map((value) => value.id), ['occ-1', 'occ-2', 'occ-3']);
    expect(project.tracks.map((value) => value.songId), ['song-a', 'song-a', 'song-b']);
    expect(project.transitions, hasLength(2));
    expect(project.transitions.first.outgoingTrackId, 'occ-1');
    expect(project.transitions.first.incomingTrackId, 'occ-2');
    expect(project.transitions.last.outgoingTrackId, 'occ-2');
    expect(project.transitions.last.incomingTrackId, 'occ-3');
    expect(project.revision, 1);
  });

  test('preserves transition decisions only for unchanged adjacent occurrences', () {
    final existing = MixProject(
      id: 'manual-1',
      name: 'Saved mix',
      createdAt: createdAt,
      rendererVersion: 'renderer-v1',
      tracks: [track('a', 'song-a'), track('b', 'song-b'), track('c', 'song-c')],
      transitions: [
        MixProjectTransition(
          id: 'custom-ab',
          outgoingTrackId: 'a',
          incomingTrackId: 'b',
          kind: DjTransitionKind.beatBlend,
          durationMs: 9000,
          locked: true,
        ),
        MixProjectTransition(
          id: 'custom-bc',
          outgoingTrackId: 'b',
          incomingTrackId: 'c',
          kind: DjTransitionKind.phraseBlend,
          durationMs: 7000,
        ),
      ],
    );

    final reordered = builder.build(
      id: 'ignored-new-id',
      name: 'Saved mix',
      createdAt: createdAt,
      modifiedAt: createdAt.add(const Duration(minutes: 1)),
      tracks: [track('x', 'song-x'), track('a', 'song-a'), track('b', 'song-b'), track('c', 'song-c')],
      existing: existing,
      newTransitionId: () => 'new-transition',
    );

    expect(reordered.id, 'manual-1');
    expect(reordered.revision, existing.revision);
    expect(reordered.rendererVersion, 'renderer-v1');
    expect(reordered.transitions, hasLength(3));
    expect(reordered.transitions.first.id, 'new-transition');
    expect(reordered.transitions.first.kind, DjTransitionKind.safeCrossfade);
    expect(reordered.transitions[1].id, 'custom-ab');
    expect(reordered.transitions[1].kind, DjTransitionKind.beatBlend);
    expect(reordered.transitions[1].locked, isTrue);
    expect(reordered.transitions.last.id, 'custom-bc');
    expect(reordered.transitions.last.kind, DjTransitionKind.phraseBlend);
  });

  test('creates an incomplete manual draft without requiring tracks', () {
    final draft = builder.build(
      id: 'empty-manual',
      name: 'Work in progress',
      createdAt: createdAt,
      modifiedAt: createdAt,
      tracks: const [],
      newTransitionId: () => 'unused',
    );
    expect(draft.tracks, isEmpty);
    expect(draft.transitions, isEmpty);
    expect(draft.creationMode, MixCreationMode.manual);
  });

  test('rejects a transition ID generator that returns duplicates', () {
    expect(
      () => builder.build(
        id: 'manual-duplicate-transition',
        name: 'Invalid generated IDs',
        createdAt: createdAt,
        modifiedAt: createdAt,
        tracks: [
          track('occ-1', 'song-a'),
          track('occ-2', 'song-b'),
          track('occ-3', 'song-c'),
        ],
        newTransitionId: () => 'same-transition',
      ),
      throwsStateError,
    );
  });

  test('rejects blank generated transition IDs', () {
    expect(
      () => builder.build(
        id: 'manual-blank-transition',
        name: 'Invalid generated ID',
        createdAt: createdAt,
        modifiedAt: createdAt,
        tracks: [track('occ-1', 'song-a'), track('occ-2', 'song-b')],
        newTransitionId: () => '  ',
      ),
      throwsStateError,
    );
  });

}
