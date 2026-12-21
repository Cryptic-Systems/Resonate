import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/mix_execution_plan.dart';
import 'package:resonate/services/mix_project_source_resolver.dart';

void main() {
  const resolver = MixProjectSourceResolver();

  MixExecutionTrack track({
    String songId = 'song-a',
    String title = 'Track A',
    int sourceEndMs = 120000,
    int sourceDurationMs = 120000,
  }) => MixExecutionTrack(
    occurrenceId: 'occurrence-a',
    songId: songId,
    title: title,
    artist: 'Artist',
    album: 'Album',
    sourceFingerprint: null,
    sourceStartMs: 0,
    sourceEndMs: sourceEndMs,
    sourceDurationMs: sourceDurationMs,
    outputStartMs: 0,
    outputDurationMs: sourceEndMs,
    gainDb: 0,
    playbackRate: 1,
    locked: false,
  );

  Song song({
    String id = 'song-a',
    String filePath = 'content://media/audio/1',
    int durationMs = 120000,
  }) => Song(
    id: id,
    title: 'Track A',
    artist: 'Artist',
    album: 'Album',
    filePath: filePath,
    duration: Duration(milliseconds: durationMs),
    dateAdded: DateTime.utc(2026, 12, 1),
  );

  test('resolves current library URI for a valid saved occurrence', () {
    final result = resolver.resolve(
      tracks: [track()],
      librarySongs: [song()],
    );

    expect(result, {'song-a': 'content://media/audio/1'});
  });

  test('rejects a library record that has disappeared', () {
    expect(
      () => resolver.resolve(tracks: [track()], librarySongs: const []),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects a blank current source URI', () {
    expect(
      () => resolver.resolve(
        tracks: [track()],
        librarySongs: [song(filePath: '  ')],
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects an unknown current source duration', () {
    expect(
      () => resolver.resolve(
        tracks: [track()],
        librarySongs: [song(durationMs: 0)],
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects a materially changed source duration', () {
    expect(
      () => resolver.resolve(
        tracks: [track()],
        librarySongs: [song(durationMs: 90000)],
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Review its cue points'),
        ),
      ),
    );
  });


  test('compares full source duration rather than the saved cue-out point', () {
    final result = resolver.resolve(
      tracks: [track(sourceEndMs: 110000, sourceDurationMs: 120000)],
      librarySongs: [song(durationMs: 120000)],
    );

    expect(result, {'song-a': 'content://media/audio/1'});
  });

  test('allows small duration metadata rounding differences', () {
    final result = resolver.resolve(
      tracks: [track()],
      librarySongs: [song(durationMs: 121000)],
    );

    expect(result.keys, ['song-a']);
  });

  test('resolves repeated song occurrences once by library identity', () {
    final result = resolver.resolve(
      tracks: [track(), track(songId: 'song-a', title: 'Repeated occurrence')],
      librarySongs: [song()],
    );
    expect(result, {'song-a': 'content://media/audio/1'});
  });
}
