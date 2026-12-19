import 'dart:async';

/// A single-flight, latest-value-wins lane for high-frequency platter updates.
///
/// At most one native command is in flight and one newest snapshot is pending.
/// Intermediate pointer samples are intentionally discarded rather than queued.
class DjScratchCommandCoalescer<T> {
  DjScratchCommandCoalescer({
    required Future<void> Function(T value) send,
    void Function(Object error, StackTrace stackTrace)? onError,
  })  : _send = send,
        _onError = onError;

  final Future<void> Function(T value) _send;
  final void Function(Object error, StackTrace stackTrace)? _onError;

  T? _pending;
  bool _hasPending = false;
  bool _sending = false;
  bool _disposed = false;
  Completer<void>? _idleCompleter;
  int _generation = 0;

  int get generation => _generation;
  bool get isSending => _sending;
  bool get hasPending => _hasPending;

  /// Completes after the current in-flight command and newest pending snapshot
  /// have both settled. A dispatched platform call is never treated as canceled.
  Future<void> waitUntilIdle() {
    if (!_sending && !_hasPending) return Future<void>.value();
    return (_idleCompleter ??= Completer<void>()).future;
  }

  /// Replaces any not-yet-sent value with the newest snapshot.
  void submit(T value) {
    if (_disposed) return;
    _pending = value;
    _hasPending = true;
    if (!_sending) {
      _sending = true;
      _idleCompleter ??= Completer<void>();
      unawaited(_drain());
    }
  }

  /// Invalidates pending work when a gesture, deck, or track changes.
  ///
  /// An already-dispatched platform call cannot be recalled; native code must
  /// continue validating deck and media identity before applying it.
  int invalidate() {
    _generation++;
    _pending = null;
    _hasPending = false;
    return _generation;
  }

  void dispose() {
    _disposed = true;
    invalidate();
  }

  Future<void> _drain() async {
    while (!_disposed && _hasPending) {
      final value = _pending as T;
      _pending = null;
      _hasPending = false;
      try {
        await _send(value);
      } catch (error, stackTrace) {
        _onError?.call(error, stackTrace);
      }
    }
    _sending = false;
    // A submit can occur between the final loop check and clearing _sending.
    if (!_disposed && _hasPending && !_sending) {
      _sending = true;
      await _drain();
      return;
    }
    // A concurrent submit may already have started the next drain. Keep the
    // shared idle future pending until that newer drain also settles.
    if (_sending || _hasPending) return;
    final idle = _idleCompleter;
    _idleCompleter = null;
    if (idle != null && !idle.isCompleted) idle.complete();
  }
}
