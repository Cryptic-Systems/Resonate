import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/song.dart';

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

  double speed(AudioPlayer player) => player.speed;

  Stream<Duration?> durationStream(AudioPlayer player) => player.durationStream;

  bool anyDeckPlaying(AudioPlayer deckA, AudioPlayer deckB) =>
      deckA.playing || deckB.playing;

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

  AudioSource sourceForSong(Song song) =>
      AudioSource.uri(_audioUri(song.filePath), tag: song);

  Future<Duration?> setSource(
    AudioPlayer player,
    AudioSource source, {
    int? initialIndex,
    Duration initialPosition = Duration.zero,
  }) => player.setAudioSource(
    source,
    initialIndex: initialIndex,
    initialPosition: initialPosition,
  );

  Future<bool> startWithPolling(AudioPlayer player) async {
    for (var attempt = 0; attempt < 12; attempt++) {
      if (player.playing) return true;
      if (attempt == 0 || attempt % 3 == 0) {
        try {
          // ignore: unawaited_futures
          player.play();
        } catch (_) {}
      }
      await Future<void>.delayed(Duration(milliseconds: 40 + attempt * 20));
    }
    return player.playing;
  }

  Future<bool> startWithRecoveryPolling(
    AudioPlayer player, {
    required Future<void> Function(int attempt) onReseek,
  }) async {
    var started = false;
    for (var attempt = 0; attempt < 16; attempt++) {
      if (attempt == 0 || attempt == 4 || attempt == 8) {
        try {
          // ignore: unawaited_futures
          player.play();
        } catch (error) {
          debugPrint('play() fire attempt $attempt failed: $error');
        }
      }
      if (player.playing) {
        started = true;
        break;
      }
      if (attempt == 6 || attempt == 12) {
        await onReseek(attempt);
        try {
          player.play();
        } catch (_) {}
      }
      await Future<void>.delayed(Duration(milliseconds: 40 + attempt * 25));
    }
    return started || player.playing;
  }

  Future<int> resumeWithPolling(
    AudioPlayer player, {
    required bool Function() shouldContinue,
  }) async {
    var attempts = 0;
    while (attempts < 12) {
      if (!shouldContinue()) return attempts;
      if (attempts == 0 || attempts == 3 || attempts == 6) {
        try {
          // ignore: unawaited_futures
          player.play();
        } catch (_) {}
      }
      attempts++;
      await Future<void>.delayed(const Duration(milliseconds: 90));
      if (!shouldContinue() || player.playing) break;
    }
    return attempts;
  }

  Uri _audioUri(String value) {
    final path = value.trim();
    if (path.startsWith('content://') ||
        path.startsWith('http://') ||
        path.startsWith('https://') ||
        path.startsWith('file://')) {
      return Uri.parse(path);
    }
    return Uri.file(path);
  }
}
