import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/playback_coordinator.dart';

void main() {
  group('PlaybackCoordinator seek lane', () {
    test('does not overlap native seek operations', () async {
      final coordinator = PlaybackCoordinator();
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      final events = <String>[];

      final first = coordinator.runSeek(() async {
        events.add('first-start');
        firstStarted.complete();
        await releaseFirst.future;
        events.add('first-end');
        return 1;
      });
      await firstStarted.future;

      final second = coordinator.runSeek(() async {
        events.add('second-start');
        events.add('second-end');
        return 2;
      });

      await Future<void>.delayed(Duration.zero);
      expect(events, ['first-start']);

      releaseFirst.complete();
      expect(await first, 1);
      expect(await second, 2);
      expect(
        events,
        ['first-start', 'first-end', 'second-start', 'second-end'],
      );
      await coordinator.drainSeeks();
    });

    test('a failed seek does not block later seeks', () async {
      final coordinator = PlaybackCoordinator();

      await expectLater(
        coordinator.runSeek<void>(() async {
          throw StateError('native seek failed');
        }),
        throwsStateError,
      );

      expect(await coordinator.runSeek(() async => 3), 3);
    });
  });
}
