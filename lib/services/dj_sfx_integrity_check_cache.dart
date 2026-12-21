import 'package:flutter/foundation.dart' show visibleForTesting;

/// Deduplicates per-asset integrity checks while allowing transient failures to retry.
class DjSfxIntegrityCheckCache {
  final Map<String, Future<void>> _checks = <String, Future<void>>{};

  Future<void> verify(String key, Future<void> Function() check) {
    final existing = _checks[key];
    if (existing != null) return existing;

    late final Future<void> pending;
    pending = Future<void>.sync(check).catchError(
      (Object error, StackTrace stackTrace) {
        // Remove only this failed attempt. A later retry may already have
        // installed a replacement future while other waiters are unwinding.
        if (identical(_checks[key], pending)) {
          _checks.remove(key);
        }
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _checks[key] = pending;
    return pending;
  }

  @visibleForTesting
  int get length => _checks.length;
}
