import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/mix_project.dart';
import 'package:resonate/services/manual_mix_arrangement_policy.dart';

void main() {
  MixProjectTrack track(String id, {bool locked = false}) => MixProjectTrack(
    id: id,
    songId: 'song-$id',
    title: id,
    artist: 'Artist',
    album: 'Album',
    durationMs: 180000,
    locked: locked,
  );

  group('ManualMixArrangementPolicy', () {
    test('only unlocked occurrences can be removed', () {
      final tracks = [track('a'), track('b', locked: true)];
      expect(ManualMixArrangementPolicy.canRemove(tracks, 0), isTrue);
      expect(ManualMixArrangementPolicy.canRemove(tracks, 1), isFalse);
      expect(ManualMixArrangementPolicy.canRemove(tracks, -1), isFalse);
      expect(ManualMixArrangementPolicy.canRemove(tracks, 2), isFalse);
    });

    test('allows moving an unlocked occurrence within an unlocked segment', () {
      final tracks = [track('a'), track('b'), track('c')];
      expect(
        ManualMixArrangementPolicy.canMove(tracks, oldIndex: 0, newIndex: 2),
        isTrue,
      );
      expect(
        ManualMixArrangementPolicy.canMove(tracks, oldIndex: 2, newIndex: 0),
        isTrue,
      );
    });

    test('a locked occurrence cannot move or be crossed', () {
      final tracks = [track('a'), track('locked', locked: true), track('c')];
      expect(
        ManualMixArrangementPolicy.canMove(tracks, oldIndex: 1, newIndex: 0),
        isFalse,
      );
      expect(
        ManualMixArrangementPolicy.canMove(tracks, oldIndex: 0, newIndex: 2),
        isFalse,
      );
      expect(
        ManualMixArrangementPolicy.canMove(tracks, oldIndex: 2, newIndex: 0),
        isFalse,
      );
    });

    test('rejects out-of-range moves', () {
      final tracks = [track('a'), track('b')];
      expect(
        ManualMixArrangementPolicy.canMove(tracks, oldIndex: -1, newIndex: 0),
        isFalse,
      );
      expect(
        ManualMixArrangementPolicy.canMove(tracks, oldIndex: 0, newIndex: 2),
        isFalse,
      );
    });

    test('a locked transition prevents removing either endpoint', () {
      final tracks = [track('a'), track('b'), track('c')];
      final transitions = [
        MixProjectTransition(
          id: 'locked-ab',
          outgoingTrackId: 'a',
          incomingTrackId: 'b',
          locked: true,
        ),
      ];

      expect(
        ManualMixArrangementPolicy.canRemove(tracks, 0, transitions: transitions),
        isFalse,
      );
      expect(
        ManualMixArrangementPolicy.canRemove(tracks, 1, transitions: transitions),
        isFalse,
      );
      expect(
        ManualMixArrangementPolicy.canRemove(tracks, 2, transitions: transitions),
        isTrue,
      );
    });

    test('a locked transition pair cannot be separated or reversed', () {
      final tracks = [track('a'), track('b'), track('c')];
      final transitions = [
        MixProjectTransition(
          id: 'locked-ab',
          outgoingTrackId: 'a',
          incomingTrackId: 'b',
          locked: true,
        ),
      ];

      expect(
        ManualMixArrangementPolicy.canMove(
          tracks,
          oldIndex: 2,
          newIndex: 0,
          transitions: transitions,
        ),
        isTrue,
      );
      expect(
        ManualMixArrangementPolicy.canMove(
          tracks,
          oldIndex: 1,
          newIndex: 2,
          transitions: transitions,
        ),
        isFalse,
      );
      expect(
        ManualMixArrangementPolicy.canMove(
          tracks,
          oldIndex: 0,
          newIndex: 1,
          transitions: transitions,
        ),
        isFalse,
      );
    });
  });
}
