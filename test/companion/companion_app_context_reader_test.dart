import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_app_context_reader.dart';
import 'package:resonate/services/companion_context_assembler.dart';

class _FakeContextSource implements CompanionAppContextSource {
  @override
  String? currentTrackTitle = 'Track A';
  @override
  String? currentTrackArtist = 'Artist A';
  @override
  bool? isPlaying = true;
  @override
  int? playbackPositionSeconds = 37;
  @override
  int? trackDurationSeconds = 214;
  @override
  int? queueLength = 5;
  @override
  String? repeatMode = 'one';
  @override
  bool? shuffleEnabled = false;
  @override
  String? activeMode = 'driving';
  @override
  bool? crossfadeEnabled = true;
  @override
  double? playbackSpeed = 1.25;
  @override
  double? playbackPitch = 0.95;
  @override
  bool? normalizationEnabled = true;
  @override
  double? targetLoudness = -14.0;
  @override
  bool? sleepTimerActive = true;
  @override
  int? sleepTimerRemainingSeconds = 600;
  @override
  int? librarySongCount = 420;
  @override
  int? favoriteCount = 31;
  @override
  bool? localIntelligenceEnabled = true;
  @override
  String? localIntelligenceAutonomy = 'Suggestions only';
}

void main() {
  group('CompanionAppContextReader', () {
    const reader = CompanionAppContextReader();

    test('maps app observations without disclosing them by default', () {
      final snapshot = reader.assemble(_FakeContextSource());

      expect(snapshot.toModelPayload(), {
        'schemaVersion': 1,
        'application': 'Resonate',
      });
    });

    test('maps each consented context category and keeps categories isolated', () {
      final snapshot = reader.assemble(_FakeContextSource());
      final payload = snapshot.toModelPayload(
        disclosure: const CompanionContextDisclosure(
          currentTrackMetadata: true,
          playbackState: true,
          activeMode: true,
          audioConfiguration: true,
          sleepTimerState: true,
          libraryCounts: true,
          localIntelligenceState: true,
        ),
      );

      expect(payload, {
        'schemaVersion': 1,
        'application': 'Resonate',
        'currentTrackTitle': 'Track A',
        'currentTrackArtist': 'Artist A',
        'isPlaying': true,
        'playbackPositionSeconds': 37,
        'trackDurationSeconds': 214,
        'queueLength': 5,
        'repeatMode': 'one',
        'shuffleEnabled': false,
        'activeMode': 'driving',
        'crossfadeEnabled': true,
        'playbackSpeed': 1.25,
        'playbackPitch': 0.95,
        'normalizationEnabled': true,
        'targetLoudness': -14.0,
        'sleepTimerActive': true,
        'sleepTimerRemainingSeconds': 600,
        'librarySongCount': 420,
        'favoriteCount': 31,
        'localIntelligenceEnabled': true,
        'localIntelligenceAutonomy': 'Suggestions only',
      });
      expect(payload.containsKey('listeningSessionSummary'), isFalse);
      expect(payload.containsKey('songId'), isFalse);
      expect(payload.containsKey('filePath'), isFalse);
    });

    test('does not include listening-session summaries from app providers', () {
      final payload = reader.assemble(_FakeContextSource()).toModelPayload(
        disclosure: const CompanionContextDisclosure(
          listeningSessionSummary: true,
        ),
      );

      expect(payload.containsKey('listeningSessionSummary'), isFalse);
    });

    test('preserves unavailable provider values as absent fields', () {
      final source = _FakeContextSource()
        ..currentTrackTitle = null
        ..trackDurationSeconds = null
        ..librarySongCount = null
        ..favoriteCount = null;

      final payload = reader.assemble(source).toModelPayload(
        disclosure: const CompanionContextDisclosure(
          currentTrackMetadata: true,
          playbackState: true,
          libraryCounts: true,
        ),
      );

      expect(payload.containsKey('currentTrackTitle'), isFalse);
      expect(payload.containsKey('trackDurationSeconds'), isFalse);
      expect(payload.containsKey('librarySongCount'), isFalse);
      expect(payload.containsKey('favoriteCount'), isFalse);
      expect(payload['isPlaying'], isTrue);
    });
  });
}
