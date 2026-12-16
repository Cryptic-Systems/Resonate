import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/mix_export_manifest.dart';

Map<String, Object?> _manifest() => {
  'schemaVersion': 1,
  'mixRevision': 2,
  'scope': 'playlist',
  'scopeId': 'playlist-1',
  'createdAtUtc': '2026-12-16T08:00:00.000Z',
  'sampleRate': 44100,
  'channels': 2,
  'bitrateKbps': 320,
  'tracks': [
    {'songId': 'a', 'title': 'A', 'artist': 'Artist A', 'album': 'Album', 'sourceUri': 'content://media/a', 'durationMs': 180000},
    {'songId': 'b', 'title': 'B', 'artist': 'Artist B', 'album': 'Album', 'sourceUri': 'content://media/b', 'durationMs': 190000},
  ],
  'transitions': [
    {
      'outgoingSongId': 'a',
      'incomingSongId': 'b',
      'kind': 'safeCrossfade',
      'outgoingStartMs': 176000,
      'incomingStartMs': 0,
      'durationMs': 4000,
      'confidence': 0.5,
      'fallback': true,
      'fallbackReason': 'insufficient_analysis_confidence',
      'steps': <Object?>[],
    },
  ],
  'dspSettings': {'masterEnabled': true, 'limiterEnabled': true},
};

void main() {
  group('MixExportManifest', () {
    test('round-trips an immutable, versioned mix snapshot', () {
      final encoded = jsonEncode(_manifest());
      final decoded = MixExportManifest.fromJson(encoded);
      final restored = MixExportManifest.fromJson(decoded.toJson());

      expect(restored.schemaVersion, 1);
      expect(restored.mixRevision, 2);
      expect(restored.tracks.map((track) => track.songId), ['a', 'b']);
      expect(restored.transitions.single.fallback, isTrue);
      expect(restored.dspSettings['limiterEnabled'], isTrue);
      expect(() => restored.tracks.add(restored.tracks.first), throwsUnsupportedError);
    });

    test('rejects a transition that does not match adjacent track order', () {
      final raw = _manifest();
      final transitions = raw['transitions'] as List;
      transitions[0] = {
        ...(transitions[0] as Map),
        'outgoingSongId': 'b',
      };
      expect(
        () => MixExportManifest.fromJson(jsonEncode(raw)),
        throwsFormatException,
      );
    });

    test('rejects unsupported sample rates and non-UTC timestamps', () {
      final badRate = _manifest()..['sampleRate'] = 192000;
      expect(() => MixExportManifest.fromJson(jsonEncode(badRate)), throwsFormatException);

      final badDate = _manifest()..['createdAtUtc'] = 'not-a-date';
      expect(() => MixExportManifest.fromJson(jsonEncode(badDate)), throwsFormatException);
    });

    test('requires exactly one transition per adjacent pair', () {
      final raw = _manifest()..['transitions'] = <Object?>[];
      expect(() => MixExportManifest.fromJson(jsonEncode(raw)), throwsFormatException);
    });
  });
}
