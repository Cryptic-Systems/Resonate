import '../models/mix_project.dart';
import '../models/song.dart';

/// Applies a library-source replacement to one stable mix occurrence.
abstract final class ManualMixTrackSourcePolicy {
  static MixProjectTrack replace({
    required MixProjectTrack current,
    required Song source,
  }) {
    final durationMs = source.duration.inMilliseconds;
    if (source.id.trim().isEmpty ||
        source.filePath.trim().isEmpty ||
        durationMs <= 0) {
      throw ArgumentError('Replacement source must have an ID, readable location, and positive duration.');
    }

    // A different source has a different timeline. Reset its source window
    // rather than carrying cue points that may exceed or misidentify it.
    return MixProjectTrack(
      id: current.id,
      songId: source.id,
      title: source.title,
      artist: source.artist,
      album: source.album,
      durationMs: durationMs,
      sourceFingerprint: null,
      timelineStartMs: current.timelineStartMs,
      cueInMs: 0,
      cueOutMs: null,
      gainDb: current.gainDb,
      playbackRate: current.playbackRate,
      included: current.included,
      locked: current.locked,
    );
  }
}
