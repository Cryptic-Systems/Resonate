import 'package:just_audio/just_audio.dart';

/// Dual just_audio engines (A primary, B crossfade/preload).
///
/// Owns construction and disposal of the two legacy players and their
/// attached Android EQ/loudness effects. Deck selection, stream binding,
/// session callbacks, and crossfade orchestration stay on [MusicProvider].
class EnginePair {
  bool _disposed = false;

  EnginePair() {
    equalizerA = AndroidEqualizer();
    equalizerB = AndroidEqualizer();
    loudnessA = AndroidLoudnessEnhancer();
    loudnessB = AndroidLoudnessEnhancer();
    // Equalizer + LoudnessEnhancer in the pipeline (34h-stable path).
    // Extra native effects stay lazy on MusicProvider — attach after session.
    playerA = AudioPlayer(
      audioPipeline: AudioPipeline(
        androidAudioEffects: [equalizerA, loudnessA],
      ),
    );
    playerB = AudioPlayer(
      audioPipeline: AudioPipeline(
        androidAudioEffects: [equalizerB, loudnessB],
      ),
    );
  }

  late final AudioPlayer playerA;
  late final AudioPlayer playerB;
  late final AndroidEqualizer equalizerA;
  late final AndroidEqualizer equalizerB;
  late final AndroidLoudnessEnhancer loudnessA;
  late final AndroidLoudnessEnhancer loudnessB;

  // Deck selection belongs to MusicProvider. EnginePair only owns the
  // two concrete players and their attached Android effects.

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try { await playerA.stop(); } catch (_) {}
    try { await playerB.stop(); } catch (_) {}
    try { await playerA.dispose(); } catch (_) {}
    try { await playerB.dispose(); } catch (_) {}
  }
}
