import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/dj_sfx_integrity_check_cache.dart';

void main() {
  test('concurrent requests share one integrity check', () async {
    final cache = DjSfxIntegrityCheckCache();
    final gate = Completer<void>();
    var calls = 0;

    Future<void> check() {
      calls++;
      return gate.future;
    }

    final first = cache.verify('asset-a', check);
    final second = cache.verify('asset-a', check);
    expect(calls, 1);

    gate.complete();
    await Future.wait([first, second]);
    expect(cache.length, 1);
    await cache.verify('asset-a', check);
    expect(calls, 1);
  });

  test('a failed integrity check is evicted and can be retried', () async {
    final cache = DjSfxIntegrityCheckCache();
    var calls = 0;

    Future<void> check() async {
      calls++;
      if (calls == 1) throw StateError('temporary asset bundle failure');
    }

    await expectLater(cache.verify('asset-a', check), throwsStateError);
    expect(cache.length, 0);

    await cache.verify('asset-a', check);
    expect(calls, 2);
    expect(cache.length, 1);
  });

  test('failure of an older waiter cannot evict a newer retry', () async {
    final cache = DjSfxIntegrityCheckCache();
    final firstGate = Completer<void>();
    var calls = 0;

    Future<void> check() {
      calls++;
      if (calls == 1) return firstGate.future;
      return Future<void>.value();
    }

    final first = cache.verify('asset-a', check);
    // Complete the first request with an error and let its eviction finish
    // before starting the replacement check.
    firstGate.completeError(StateError('temporary failure'));
    await expectLater(first, throwsStateError);
    await cache.verify('asset-a', check);
    expect(calls, 2);
    expect(cache.length, 1);
  });
}
