import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/screens/dj_console_scratch_gesture_command_lane.dart';

void main() {
  group('DjScratchGestureCommandLane', () {
    test('coalesces movement and gives release priority over pending updates', () async {
      final first = Completer<void>();
      final sent = <DjScratchGestureCommand>[];
      final lane = DjScratchGestureCommandLane(send: (command) async {
        sent.add(command);
        if (sent.length == 1) await first.future;
      });
      final generation = lane.begin(deckId: 'A', expectedMediaId: 'track-1');

      lane.update(generation: generation, deckId: 'A', expectedMediaId: 'track-1',
          velocity: 0.5, anchor: const Duration(seconds: 1));
      lane.update(generation: generation, deckId: 'A', expectedMediaId: 'track-1',
          velocity: -1.5, anchor: const Duration(seconds: 2));
      lane.release(generation: generation, deckId: 'A', expectedMediaId: 'track-1',
          anchor: const Duration(seconds: 3));

      expect(sent, hasLength(1));
      expect(sent.single.active, isTrue);
      first.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(sent, hasLength(2));
      expect(sent.last.active, isFalse);
      expect(sent.last.anchor, const Duration(seconds: 3));
      lane.dispose();
    });

    test('waitUntilIdle waits for the serialized release handoff', () async {
      final releaseStarted = Completer<void>();
      final finishRelease = Completer<void>();
      final sent = <DjScratchGestureCommand>[];
      final lane = DjScratchGestureCommandLane(send: (command) async {
        sent.add(command);
        if (!command.active) {
          releaseStarted.complete();
          await finishRelease.future;
        }
      });
      final generation = lane.begin(deckId: 'A', expectedMediaId: 'track');
      lane.update(
        generation: generation,
        deckId: 'A',
        expectedMediaId: 'track',
        velocity: 1.25,
        anchor: const Duration(seconds: 2),
      );
      lane.release(
        generation: generation,
        deckId: 'A',
        expectedMediaId: 'track',
        anchor: const Duration(seconds: 3),
      );
      final idle = lane.waitUntilIdle();
      await releaseStarted.future;
      var completed = false;
      idle.then((_) => completed = true);
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      finishRelease.complete();
      await idle;
      expect(completed, isTrue);
      expect(sent.last.active, isFalse);
      lane.dispose();
    });

    test('rejects stale generation and mismatched deck or media identity', () async {
      final sent = <DjScratchGestureCommand>[];
      final lane = DjScratchGestureCommandLane(send: (command) async => sent.add(command));
      final oldGeneration = lane.begin(deckId: 'A', expectedMediaId: 'old-track');
      final newGeneration = lane.begin(deckId: 'B', expectedMediaId: 'new-track');

      lane.update(generation: oldGeneration, deckId: 'A', expectedMediaId: 'old-track',
          velocity: 1, anchor: Duration.zero);
      lane.update(generation: newGeneration, deckId: 'A', expectedMediaId: 'new-track',
          velocity: 1, anchor: Duration.zero);
      lane.update(generation: newGeneration, deckId: 'B', expectedMediaId: 'old-track',
          velocity: 1, anchor: Duration.zero);
      lane.update(generation: newGeneration, deckId: 'B', expectedMediaId: 'new-track',
          velocity: 1, anchor: const Duration(milliseconds: 20));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(sent, hasLength(1));
      expect(sent.single.deckId, 'B');
      expect(sent.single.expectedMediaId, 'new-track');
      lane.dispose();
    });

    test('release carries whether a native tail capture was acquired', () async {
      final sent = <DjScratchGestureCommand>[];
      final lane = DjScratchGestureCommandLane(
        send: (command) async => sent.add(command),
      );
      final generation = lane.begin(deckId: 'A', expectedMediaId: 'track');
      lane.release(
        generation: generation,
        deckId: 'A',
        expectedMediaId: 'track',
        anchor: const Duration(seconds: 3),
        releaseCaptureStarted: false,
      );
      await lane.waitUntilIdle();
      expect(sent.single.releaseCaptureStarted, isFalse);

      final next = lane.begin(deckId: 'B', expectedMediaId: 'other-track');
      lane.release(
        generation: next,
        deckId: 'B',
        expectedMediaId: 'other-track',
        anchor: const Duration(seconds: 5),
        releaseCaptureStarted: true,
      );
      await lane.waitUntilIdle();
      expect(sent.last.releaseCaptureStarted, isTrue);
      lane.dispose();
    });

    test('invalidation clears pending movement and prevents late release', () async {
      final first = Completer<void>();
      final sent = <DjScratchGestureCommand>[];
      final lane = DjScratchGestureCommandLane(send: (command) async {
        sent.add(command);
        if (sent.length == 1) await first.future;
      });
      final generation = lane.begin(deckId: 'A', expectedMediaId: 'track');
      lane.update(generation: generation, deckId: 'A', expectedMediaId: 'track',
          velocity: 1, anchor: const Duration(seconds: 1));
      lane.update(generation: generation, deckId: 'A', expectedMediaId: 'track',
          velocity: 2, anchor: const Duration(seconds: 2));
      lane.invalidate();
      lane.release(generation: generation, deckId: 'A', expectedMediaId: 'track',
          anchor: const Duration(seconds: 3));
      first.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(sent, hasLength(1));
      lane.dispose();
    });
    test('drops queued release after a movement command fails', () async {
      final movementStarted = Completer<void>();
      final failMovement = Completer<void>();
      final sent = <DjScratchGestureCommand>[];
      final errors = <Object>[];
      final lane = DjScratchGestureCommandLane(
        send: (command) async {
          sent.add(command);
          if (command.active) {
            movementStarted.complete();
            await failMovement.future;
            throw StateError('movement rejected');
          }
        },
        onError: (error, _) => errors.add(error),
      );
      final generation = lane.begin(deckId: 'A', expectedMediaId: 'track');
      lane.update(
        generation: generation,
        deckId: 'A',
        expectedMediaId: 'track',
        velocity: -1.0,
        anchor: const Duration(seconds: 2),
      );
      await movementStarted.future;
      lane.release(
        generation: generation,
        deckId: 'A',
        expectedMediaId: 'track',
        anchor: const Duration(seconds: 3),
        releaseCaptureStarted: true,
      );
      failMovement.complete();
      await lane.waitUntilIdle();

      expect(sent, hasLength(1));
      expect(sent.single.active, isTrue);
      expect(errors, hasLength(1));
      expect(lane.isActive, isFalse);
      lane.dispose();
    });

    test('reports a failed release while allowing the idle barrier to settle', () async {
      final sent = <DjScratchGestureCommand>[];
      final errors = <Object>[];
      final lane = DjScratchGestureCommandLane(
        send: (command) async {
          sent.add(command);
          if (!command.active) throw StateError('release rejected');
        },
        onError: (error, _) => errors.add(error),
      );
      final generation = lane.begin(deckId: 'A', expectedMediaId: 'track');
      lane.release(
        generation: generation,
        deckId: 'A',
        expectedMediaId: 'track',
        anchor: const Duration(seconds: 4),
      );

      await lane.waitUntilIdle();

      expect(sent, hasLength(1));
      expect(sent.single.active, isFalse);
      expect(errors, hasLength(1));
      expect(errors.single, isA<StateError>());
      expect(lane.isSending, isFalse);
      lane.dispose();
    });

  });
}
