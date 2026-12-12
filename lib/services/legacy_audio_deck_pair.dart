import 'package:just_audio/just_audio.dart';

/// Owns the lazily-created legacy A/B playback decks and their per-deck
/// Android effects. MusicProvider retains playback policy and observation.
class LegacyAudioDeckPair {
  AudioPlayer? _playerA;
  AudioPlayer? _playerB;
  bool _disposed = false;

  bool get isDisposed => _disposed;
  bool get isConstructed => _playerA != null && _playerB != null;

  AudioPlayer? get playerAOrNull => _playerA;
  AudioPlayer? get playerBOrNull => _playerB;

  AudioPlayer get playerA => _playerA ??
      (throw StateError('Legacy deck A has not been initialized.'));
  AudioPlayer get playerB => _playerB ??
      (throw StateError('Legacy deck B has not been initialized.'));
  void ensurePlayers() {
    if (_disposed) {
      throw StateError('Legacy audio decks have already been disposed.');
    }
    if (_playerA != null) return;

    // Equalizer processing belongs to the Media3 DSP graph. The legacy
    // compatibility decks must not create a parallel Android effects chain.
    _playerA = AudioPlayer();
    _playerB = AudioPlayer();
  }

  Future<void> dispose({
    required Future<void> Function(AudioPlayer?) stopPlayer,
  }) async {
    if (_disposed) return;
    _disposed = true;

    final playerA = _playerA;
    final playerB = _playerB;
    _playerA = null;
    _playerB = null;

    try {
      await stopPlayer(playerA);
    } catch (_) {}
    try {
      await stopPlayer(playerB);
    } catch (_) {}
    try {
      await playerA?.dispose();
    } catch (_) {}
    try {
      await playerB?.dispose();
    } catch (_) {}
  }
}
