import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/screens/dj_console_scratch_command_coalescer.dart';

void main() {
  group('DjScratchCommandCoalescer', () {
    test('keeps one in-flight command and only the newest pending value', () async {
      final first = Completer<void>();
      final sent = <int>[];
      final lane = DjScratchCommandCoalescer<int>(
        send: (value) async {
          sent.add(value);
          if (value == 1) await first.future;
        },
      );

      lane.submit(1);
      lane.submit(2);
      lane.submit(3);
      expect(lane.isSending, isTrue);
      expect(lane.hasPending, isTrue);
      expect(sent, <int>[1]);

      first.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(sent, <int>[1, 3]);
      expect(lane.isSending, isFalse);
      expect(lane.hasPending, isFalse);
    });

    test('invalidating drops pending snapshots but cannot recall in-flight call', () async {
      final first = Completer<void>();
      final sent = <String>[];
      final lane = DjScratchCommandCoalescer<String>(
        send: (value) async {
          sent.add(value);
          if (value == 'old-in-flight') await first.future;
        },
      );

      lane.submit('old-in-flight');
      lane.submit('stale-pending');
      final generation = lane.invalidate();
      expect(generation, 1);
      first.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(sent, <String>['old-in-flight']);
      expect(lane.hasPending, isFalse);
    });

    test('continues draining after a failed send', () async {
      final sent = <int>[];
      final errors = <Object>[];
      final lane = DjScratchCommandCoalescer<int>(
        send: (value) async {
          sent.add(value);
          if (value == 1) throw StateError('transient');
        },
        onError: (error, _) => errors.add(error),
      );

      lane.submit(1);
      lane.submit(2);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(sent, <int>[1, 2]);
      expect(errors, hasLength(1));
      expect(lane.isSending, isFalse);
    });

    test('dispose clears pending values and rejects later submissions', () async {
      final first = Completer<void>();
      final sent = <int>[];
      final lane = DjScratchCommandCoalescer<int>(
        send: (value) async {
          sent.add(value);
          if (value == 1) await first.future;
        },
      );

      lane.submit(1);
      lane.submit(2);
      lane.dispose();
      lane.submit(3);
      first.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(sent, <int>[1]);
      expect(lane.hasPending, isFalse);
    });
  });
}
