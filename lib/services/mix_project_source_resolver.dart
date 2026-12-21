import '../models/song.dart';
import 'mix_execution_plan.dart';

/// Resolves saved mix occurrences against the current library snapshot.
///
/// A saved occurrence retains its source duration and cue boundaries. Export
/// must not silently apply those boundaries to a materially different source.
class MixProjectSourceResolver {
  const MixProjectSourceResolver({this.durationToleranceMs = 1500});

  final int durationToleranceMs;

  Map<String, String> resolve({
    required Iterable<MixExecutionTrack> tracks,
    required Iterable<Song> librarySongs,
  }) {
    if (durationToleranceMs < 0) {
      throw ArgumentError.value(
        durationToleranceMs,
        'durationToleranceMs',
        'Must not be negative.',
      );
    }

    final songsById = <String, Song>{
      for (final song in librarySongs) song.id: song,
    };
    final sourceUris = <String, String>{};

    for (final track in tracks) {
      final song = songsById[track.songId];
      if (song == null) {
        throw FormatException(
          '“${track.title}” is no longer available in the library. '
          'Locate or replace it before exporting.',
        );
      }

      final sourceUri = song.filePath.trim();
      if (sourceUri.isEmpty) {
        throw FormatException(
          'The library source for “${track.title}” has no readable location. '
          'Locate or replace it before exporting.',
        );
      }

      final currentDurationMs = song.duration.inMilliseconds;
      if (currentDurationMs <= 0) {
        throw FormatException(
          'The current duration of “${track.title}” is unavailable. '
          'Rescan the track before exporting.',
        );
      }
      if ((currentDurationMs - track.sourceDurationMs).abs() >
          durationToleranceMs) {
        throw FormatException(
          'The source for “${track.title}” has changed duration '
          '(${track.sourceDurationMs} ms saved, $currentDurationMs ms in the library). '
          'Review its cue points before exporting.',
        );
      }

      sourceUris[track.songId] = sourceUri;
    }

    return Map<String, String>.unmodifiable(sourceUris);
  }
}
