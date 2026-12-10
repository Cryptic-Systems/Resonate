import 'package:just_audio/just_audio.dart';

/// Owns the lazily-created legacy A/B playback decks and their per-deck
/// Android effects. MusicProvider retains playback policy and observation.
class LegacyAudioDeckPair {
  AudioPlayer? _playerA;
  AudioPlayer? _playerB;
  AndroidEqualizer? _equalizerA;
  AndroidEqualizer? _equalizerB;
  AndroidLoudnessEnhancer? _loudnessA;
  AndroidLoudnessEnhancer? _loudnessB;
  bool _disposed = false;

  bool get isDisposed => _disposed;
  bool get isConstructed => _playerA != null && _playerB != null;

  AudioPlayer? get playerAOrNull => _playerA;
  AudioPlayer? get playerBOrNull => _playerB;

  AudioPlayer get playerA => _playerA ??
      (throw StateError('Legacy deck A has not been initialized.'));
  AudioPlayer get playerB => _playerB ??
      (throw StateError('Legacy deck B has not been initialized.'));
  AndroidEqualizer get equalizerA => _equalizerA ??
      (throw StateError('Legacy deck A equalizer has not been initialized.'));
  AndroidEqualizer get equalizerB => _equalizerB ??
      (throw StateError('Legacy deck B equalizer has not been initialized.'));
  AndroidLoudnessEnhancer get loudnessA => _loudnessA ??
      (throw StateError('Legacy deck A loudness enhancer has not been initialized.'));
  AndroidLoudnessEnhancer get loudnessB => _loudnessB ??
      (throw StateError('Legacy deck B loudness enhancer has not been initialized.'));

  void ensurePlayers() {
    if (_disposed) {
      throw StateError('Legacy audio decks have already been disposed.');
    }
    if (_playerA != null) return;

    final equalizerA = AndroidEqualizer();
    final equalizerB = AndroidEqualizer();
    final loudnessA = AndroidLoudnessEnhancer();
    final loudnessB = AndroidLoudnessEnhancer();

    _equalizerA = equalizerA;
    _equalizerB = equalizerB;
    _loudnessA = loudnessA;
    _loudnessB = loudnessB;
    _playerA = AudioPlayer(
      audioPipeline: AudioPipeline(
        androidAudioEffects: [equalizerA, loudnessA],
      ),
    );
    _playerB = AudioPlayer(
      audioPipeline: AudioPipeline(
        androidAudioEffects: [equalizerB, loudnessB],
      ),
    );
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
    _equalizerA = null;
    _equalizerB = null;
    _loudnessA = null;
    _loudnessB = null;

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
