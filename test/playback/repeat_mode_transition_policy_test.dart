import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/playback/repeat_mode_transition_policy.dart';

void main() {
  group('RepeatModeTransitionPolicy', () {
    test('ignores a delayed completion from the retired deck after a self-handoff', () {
      expect(
        RepeatModeTransitionPolicy.shouldIgnoreRetiredDeckCompletion(
          isCompleted: true,
          retiredDeckId: 'A',
          retiredSongId: 'track-a',
          eventDeckId: 'A',
          eventSongId: 'track-a',
        ),
        isTrue,
      );
    });

    test('does not ignore completion from the newly promoted deck for the same song', () {
      expect(
        RepeatModeTransitionPolicy.shouldIgnoreRetiredDeckCompletion(
          isCompleted: true,
          retiredDeckId: 'A',
          retiredSongId: 'track-a',
          eventDeckId: 'B',
          eventSongId: 'track-a',
        ),
        isFalse,
      );
    });

    test('does not ignore a later completion for a different song on the retired deck', () {
      expect(
        RepeatModeTransitionPolicy.shouldIgnoreRetiredDeckCompletion(
          isCompleted: true,
          retiredDeckId: 'A',
          retiredSongId: 'track-a',
          eventDeckId: 'A',
          eventSongId: 'track-b',
        ),
        isFalse,
      );
    });

    test('does not ignore a non-completed state from the retired deck', () {
      expect(
        RepeatModeTransitionPolicy.shouldIgnoreRetiredDeckCompletion(
          isCompleted: false,
          retiredDeckId: 'A',
          retiredSongId: 'track-a',
          eventDeckId: 'A',
          eventSongId: 'track-a',
        ),
        isFalse,
      );
    });

    test('Repeat One schedules a self-crossfade when crossfade is enabled', () {
      expect(
        RepeatModeTransitionPolicy.shouldScheduleAutomaticSelfCrossfade(
          repeatOne: true,
        ),
        isTrue,
      );
    });

    test('Repeat Off and Repeat All do not schedule automatic self-crossfade', () {
      expect(
        RepeatModeTransitionPolicy.shouldScheduleAutomaticSelfCrossfade(
          repeatOne: false,
        ),
        isFalse,
      );
    });

    test('does not cancel an already promoted Media3 crossfade', () {
      final promoted = RepeatModeTransitionPolicy.isMedia3HandoffPromoted(
        media3SessionActive: true,
        crossfadeStatus: 'completed',
        preloadedSongId: 'track-b',
        outgoingSongId: 'track-a',
        media3CurrentSongId: 'track-b',
      );

      expect(promoted, isTrue);
      expect(
        RepeatModeTransitionPolicy.shouldCancelAutomaticWork(
          transitionActive: true,
          repeatSelfFadeInProgress: false,
          media3HandoffPromoted: promoted,
        ),
        isFalse,
      );
    });

    test('recognizes promotion when the incoming media item arrives first', () {
      expect(
        RepeatModeTransitionPolicy.isMedia3HandoffPromoted(
          media3SessionActive: true,
          crossfadeStatus: 'fading',
          preloadedSongId: 'track-b',
          outgoingSongId: 'track-a',
          media3CurrentSongId: 'track-b',
        ),
        isTrue,
      );
    });

    test('does not mistake a same-track Repeat One preload for promotion', () {
      expect(
        RepeatModeTransitionPolicy.isMedia3HandoffPromoted(
          media3SessionActive: true,
          crossfadeStatus: 'ready',
          preloadedSongId: 'track-a',
          outgoingSongId: 'track-a',
          media3CurrentSongId: 'track-a',
        ),
        isFalse,
      );
    });

    test('still cancels a preload that has not promoted', () {
      final promoted = RepeatModeTransitionPolicy.isMedia3HandoffPromoted(
        media3SessionActive: true,
        crossfadeStatus: 'preparing',
        preloadedSongId: 'track-b',
        outgoingSongId: 'track-a',
        media3CurrentSongId: 'track-a',
      );

      expect(promoted, isFalse);
      expect(
        RepeatModeTransitionPolicy.shouldCancelAutomaticWork(
          transitionActive: true,
          repeatSelfFadeInProgress: false,
          media3HandoffPromoted: promoted,
        ),
        isTrue,
      );
    });

    test('preserves an already audible Repeat One self-fade', () {
      expect(
        RepeatModeTransitionPolicy.shouldCancelAutomaticWork(
          transitionActive: true,
          repeatSelfFadeInProgress: true,
          media3HandoffPromoted: false,
        ),
        isFalse,
      );
    });

    test('does nothing when no automatic transition is active', () {
      expect(
        RepeatModeTransitionPolicy.shouldCancelAutomaticWork(
          transitionActive: false,
          repeatSelfFadeInProgress: false,
          media3HandoffPromoted: false,
        ),
        isFalse,
      );
    });
  });
}
