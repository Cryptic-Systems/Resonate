import 'package:just_audio/just_audio.dart';

/// Concrete just_audio transport operations retained for the no-Media3
/// compatibility path. Playback policy and engine ownership stay elsewhere.
class LegacyAudioTransport {
  void requestPlaybackStart(AudioPlayer player) {
    try {
      // ignore: unawaited_futures
      player.play();
    } catch (_) {}
  }

  Stream<PlayerState> playerStateStream(AudioPlayer player) =>
      player.playerStateStream;

  Stream<int?> currentIndexStream(AudioPlayer player) =>
      player.currentIndexStream;

  Stream<int?> androidAudioSessionIdStream(AudioPlayer player) =>
      player.androidAudioSessionIdStream;

  Stream<Duration> positionStream(AudioPlayer player) =>
      player.positionStream;

  int? androidAudioSessionId(AudioPlayer player) =>
      player.androidAudioSessionId;

  ProcessingState processingState(AudioPlayer player) =>
      player.processingState;

  Duration? duration(AudioPlayer player) => player.duration;

  Duration position(AudioPlayer player) => player.position;

  bool isPlaying(AudioPlayer player) => player.playing;

  bool isPlayingOrFalse(AudioPlayer? player) => player?.playing ?? false;

  bool hasSource(AudioPlayer player) => player.audioSource != null;

  double volume(AudioPlayer player) => player.volume;

  Stream<Duration?> durationStream(AudioPlayer player) => player.durationStream;

  Future<void> stop(AudioPlayer? player) async {
    if (player == null) return;
    await player.stop();
  }

  Future<void> play(AudioPlayer player) => player.play();

  Future<void> setVolume(AudioPlayer player, double volume) =>
      player.setVolume(volume);

  Future<void> pause(AudioPlayer player) => player.pause();

  Future<void> seek(
    AudioPlayer player,
    Duration position, {
    int? index,
  }) => player.seek(position, index: index);

  Future<void> setRepeatMode(AudioPlayer player, LoopMode mode) =>
      player.setLoopMode(mode);

  Future<void> setSpeed(AudioPlayer player, double speed) =>
      player.setSpeed(speed);

  Future<void> setPitch(AudioPlayer player, double pitch) =>
      player.setPitch(pitch);

}
