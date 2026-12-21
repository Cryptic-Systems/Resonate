import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/mix_project.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/manual_mix_track_source_policy.dart';

void main() {
  final source = Song(
    id: 'replacement-song',
    title: 'Replacement',
    artist: 'New Artist',
    album: 'New Album',
    filePath: 'content://media/audio/2',
    duration: const Duration(minutes: 4),
    dateAdded: DateTime.utc(2026, 12, 21),
  );

  test('replaces source identity and resets unsafe source cues', () {
    final current = MixProjectTrack(
      id: 'stable-occurrence',
      songId: 'old-song',
      title: 'Old Track',
      artist: 'Old Artist',
      album: 'Old Album',
      durationMs: 180000,
      sourceFingerprint: 'old-fingerprint',
      timelineStartMs: 12000,
      cueInMs: 45000,
      cueOutMs: 170000,
      gainDb: -3,
      playbackRate: 1.2,
      included: false,
      locked: true,
    );

    final replacement = ManualMixTrackSourcePolicy.replace(
      current: current,
      source: source,
    );

    expect(replacement.id, current.id);
    expect(replacement.songId, source.id);
    expect(replacement.title, source.title);
    expect(replacement.durationMs, 240000);
    expect(replacement.sourceFingerprint, isNull);
    expect(replacement.timelineStartMs, 12000);
    expect(replacement.cueInMs, 0);
    expect(replacement.cueOutMs, isNull);
    expect(replacement.gainDb, -3);
    expect(replacement.playbackRate, 1.2);
    expect(replacement.included, isFalse);
    expect(replacement.locked, isTrue);
  });

  test('rejects sources without a readable location or duration', () {
    final current = MixProjectTrack(
      id: 'occurrence',
      songId: 'old',
      title: 'Old',
      artist: '',
      album: '',
      durationMs: 180000,
    );
    final invalid = Song(
      id: 'bad',
      title: 'Bad',
      artist: '',
      album: '',
      filePath: '',
      duration: Duration.zero,
      dateAdded: DateTime.utc(2026, 12, 21),
    );

    expect(
      () => ManualMixTrackSourcePolicy.replace(current: current, source: invalid),
      throwsArgumentError,
    );
  });
}
