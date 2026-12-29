import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_context_assembler.dart';

void main() {
  group('CompanionContextAssembler', () {
    const assembler = CompanionContextAssembler();

    test('defaults to no user-data disclosure', () {
      final snapshot = assembler.assemble(const CompanionContextInput(
        currentTrackTitle: 'Private Track',
        currentTrackArtist: 'Private Artist',
        isPlaying: true,
        activeMode: 'Driving',
        librarySongCount: 500,
      ));

      expect(snapshot.toModelPayload(), {
        'schemaVersion': 1,
        'application': 'Resonate',
      });
    });

    test('includes only individually disclosed context categories', () {
      final snapshot = assembler.assemble(const CompanionContextInput(
        currentTrackTitle: 'Track A',
        currentTrackArtist: 'Artist A',
        isPlaying: true,
        playbackPositionSeconds: 42,
        trackDurationSeconds: 180,
        queueLength: 7,
        activeMode: 'Work',
        crossfadeEnabled: true,
        equalizerPreset: 'Flat',
        librarySongCount: 300,
        favoriteCount: 20,
        listeningSessionSummary: 'A calm session',
      ));

      final payload = snapshot.toModelPayload(
        disclosure: const CompanionContextDisclosure(
          currentTrackMetadata: true,
          activeMode: true,
          libraryCounts: true,
        ),
      );

      expect(payload['currentTrackTitle'], 'Track A');
      expect(payload['currentTrackArtist'], 'Artist A');
      expect(payload['activeMode'], 'Work');
      expect(payload['librarySongCount'], 300);
      expect(payload['favoriteCount'], 20);
      expect(payload.containsKey('isPlaying'), isFalse);
      expect(payload.containsKey('queueLength'), isFalse);
      expect(payload.containsKey('equalizerPreset'), isFalse);
      expect(payload.containsKey('listeningSessionSummary'), isFalse);
    });

    test('filters blank text and invalid negative counters', () {
      final snapshot = assembler.assemble(const CompanionContextInput(
        currentTrackTitle: '  ',
        currentTrackArtist: 'Artist A',
        playbackPositionSeconds: -1,
        trackDurationSeconds: -10,
        queueLength: 0,
      ));

      final payload = snapshot.toModelPayload(
        disclosure: const CompanionContextDisclosure(
          currentTrackMetadata: true,
          playbackState: true,
        ),
      );

      expect(payload.containsKey('currentTrackTitle'), isFalse);
      expect(payload['currentTrackArtist'], 'Artist A');
      expect(payload.containsKey('playbackPositionSeconds'), isFalse);
      expect(payload.containsKey('trackDurationSeconds'), isFalse);
      expect(payload['queueLength'], 0);
    });

    test('payload is immutable and excludes identifiers and paths', () {
      final snapshot = assembler.assemble(const CompanionContextInput(
        currentTrackTitle: 'Track A',
      ));
      final payload = snapshot.toModelPayload(
        disclosure: const CompanionContextDisclosure(
          currentTrackMetadata: true,
        ),
      );

      expect(() => payload['songId'] = 'internal-id', throwsUnsupportedError);
      expect(payload.keys, isNot(contains('songId')));
      expect(payload.keys, isNot(contains('filePath')));
    });
  });
}
