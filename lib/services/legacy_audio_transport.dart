import 'package:just_audio/just_audio.dart';

/// Minimal teardown/verification adapter for the retired decks. It cannot
/// start, seek, pause, or otherwise participate in playback.
class LegacyAudioTransport {
  bool isPlaying(AudioPlayer player) => player.playing;

  Future<void> stop(AudioPlayer? player) async {
    if (player == null) return;
    await player.stop();
  }
}
