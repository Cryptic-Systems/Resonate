import 'dart:async';

import 'dj_console_scratch_command_coalescer.dart';

/// Identity-bound command emitted by a physical platter gesture.
class DjScratchGestureCommand {
  const DjScratchGestureCommand({
    required this.deckId,
    required this.expectedMediaId,
    required this.generation,
    required this.active,
    required this.velocity,
    required this.anchor,
    this.releaseCaptureStarted = false,
  });

  final String deckId;
  final String expectedMediaId;
  final int generation;
  final bool active;
  final double velocity;
  final Duration anchor;
  final bool releaseCaptureStarted;
}

/// Binds high-rate platter updates to one deck/track gesture.
///
/// A release is submitted through the same single-flight lane after replacing
/// any pending movement snapshot. Thus release cannot be overtaken by stale
/// queued movement, while an already-dispatched platform call is allowed to
/// finish and remains protected by native deck/media identity validation.
class DjScratchGestureCommandLane {
  DjScratchGestureCommandLane({
    required Future<void> Function(DjScratchGestureCommand command) send,
    void Function(Object error, StackTrace stackTrace)? onError,
  }) : _send = send {
    _coalescer = DjScratchCommandCoalescer<DjScratchGestureCommand>(
      send: _sendIfCurrent,
      onError: onError,
    );
  }

  final Future<void> Function(DjScratchGestureCommand command) _send;
  late final DjScratchCommandCoalescer<DjScratchGestureCommand> _coalescer;

  String? _deckId;
  String? _mediaId;
  int _generation = 0;
  bool _active = false;
  bool _disposed = false;

  int get generation => _generation;
  bool get isActive => _active;
  bool get isSending => _coalescer.isSending;

  /// Wait until the release command and all preceding dispatched work settle.
  Future<void> waitUntilIdle() => _coalescer.waitUntilIdle();

  /// Starts a new identity scope and invalidates every pending old snapshot.
  int begin({required String deckId, required String expectedMediaId}) {
    if (_disposed) throw StateError('Scratch command lane is disposed.');
    if ((deckId != 'A' && deckId != 'B') || expectedMediaId.trim().isEmpty) {
      throw ArgumentError('A physical deck and non-empty media identity are required.');
    }
    _generation++;
    _coalescer.invalidate();
    _deckId = deckId;
    _mediaId = expectedMediaId;
    _active = true;
    return _generation;
  }

  /// Publishes the latest signed velocity and cursor for the active gesture.
  void update({
    required int generation,
    required String deckId,
    required String expectedMediaId,
    required double velocity,
    required Duration anchor,
  }) {
    if (!_matches(generation, deckId, expectedMediaId) ||
        !velocity.isFinite || velocity.abs() > 4.0 || anchor.isNegative) {
      return;
    }
    _coalescer.submit(DjScratchGestureCommand(
      deckId: deckId,
      expectedMediaId: expectedMediaId,
      generation: generation,
      active: true,
      velocity: velocity,
      anchor: anchor,
      releaseCaptureStarted: false,
    ));
  }

  /// Replaces pending motion with the release snapshot; it is therefore the
  /// next command after any already-dispatched update, never behind a backlog.
  void release({
    required int generation,
    required String deckId,
    required String expectedMediaId,
    required Duration anchor,
    bool releaseCaptureStarted = false,
  }) {
    if (!_matches(generation, deckId, expectedMediaId) || anchor.isNegative) {
      return;
    }
    _active = false;
    _coalescer.submit(DjScratchGestureCommand(
      deckId: deckId,
      expectedMediaId: expectedMediaId,
      generation: generation,
      active: false,
      velocity: 1.0,
      anchor: anchor,
      releaseCaptureStarted: releaseCaptureStarted,
    ));
  }

  /// Invalidates pending movement on pause, deck promotion, track replacement,
  /// interruption or widget disposal. It cannot recall a native call in flight.
  void invalidate() {
    if (_disposed) return;
    _generation++;
    _active = false;
    _deckId = null;
    _mediaId = null;
    _coalescer.invalidate();
  }

  bool _matches(int generation, String deckId, String mediaId) =>
      !_disposed &&
      _active &&
      generation == _generation &&
      deckId == _deckId &&
      mediaId == _mediaId;

  Future<void> _sendIfCurrent(DjScratchGestureCommand command) async {
    if (_disposed ||
        command.generation != _generation ||
        command.deckId != _deckId ||
        command.expectedMediaId != _mediaId) {
      return;
    }
    // Release commands are still valid after _active becomes false.
    if (!command.active && command.generation == _generation) {
      try {
        await _send(command);
      } catch (_) {
        // A failed native write makes the rest of this gesture untrustworthy.
        // Drop any queued release/movement snapshots so they cannot race the
        // caller's abort + single-seek recovery path.
        invalidate();
        rethrow;
      }
      return;
    }
    if (_active) {
      try {
        await _send(command);
      } catch (_) {
        // Do not send a queued pointer-up after a failed movement command:
        // the capture may already have been aborted by the error handler.
        invalidate();
        rethrow;
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _active = false;
    _deckId = null;
    _mediaId = null;
    _generation++;
    _coalescer.dispose();
  }
}
