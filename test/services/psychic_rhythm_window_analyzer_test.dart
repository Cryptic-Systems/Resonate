import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/analysis/dj_pcm_profile_analyzer.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/psychic_rhythm_window_analyzer.dart';
import 'package:resonate/services/psychic_track_analysis_bridge.dart';

Uint8List _pulseTrain({
  required int sampleRate,
  required int seconds,
  required double pulsePeriodSeconds,
  bool antiPhase = false,
}) {
  const channels = 2;
  final frames = sampleRate * seconds;
  final bytes = ByteData(frames * channels * 2);
  final pulseFrames = (sampleRate * pulsePeriodSeconds).round();
  final pulseWidth = (sampleRate * 0.045).round();
  for (var frame = 0; frame < frames; frame++) {
    final inPulse = frame % pulseFrames < pulseWidth;
    final sample = inPulse
        ? (((frame % 2) == 0) ? 22000 : -22000)
        : 0;
    for (var channel = 0; channel < channels; channel++) {
      bytes.setInt16(
        (frame * channels + channel) * 2,
        channel == 1 && antiPhase ? -sample : sample,
        Endian.little,
      );
    }
  }
  return bytes.buffer.asUint8List();
}

void main() {
  group('PsychicTrackAnalysisBridge track identity', () {
    test('includes searchable recording metadata without leaking file paths', () {
      final identity = PsychicTrackAnalysisBridge.buildTrackIdentity(
        Song(
          id: 'local-opaque-id',
          title: 'Example Track',
          artist: 'Example Artist',
          album: 'Example Album',
          filePath: '/private/music/example.flac',
          duration: const Duration(minutes: 3, seconds: 42),
          dateAdded: DateTime.utc(2026, 1, 1),
        ),
        analysisFingerprint: '0123456789abcdef',
      );
      expect(identity['title'], 'Example Track');
      expect(identity['artist'], 'Example Artist');
      expect(identity['album'], 'Example Album');
      expect(identity['externalLookupQuery'],
          'Example Artist Example Track Example Album');
      expect(identity['localLibraryId'], 'local-opaque-id');
      expect((identity['catalogIdentifiers'] as Map)['isrc'], isNull);
      expect(
        (identity['audioRevision'] as Map)['fingerprintScope'],
        'internal_sampled_window_revision_not_catalog_match',
      );
      expect((identity['privacy'] as Map)['filePathIncluded'], isFalse);
      expect(identity.values.toString(), isNot(contains('/private/music')));
    });

    test('marks missing catalog metadata instead of inventing identifiers', () {
      final identity = PsychicTrackAnalysisBridge.buildTrackIdentity(
        Song(
          id: 'id-2',
          title: 'Unknown Title',
          artist: 'Unknown Artist',
          album: 'Unknown Album',
          filePath: 'content://private/provider/item',
          duration: Duration.zero,
          dateAdded: DateTime.utc(2026, 1, 1),
        ),
        analysisFingerprint: 'abc',
      );
      expect(identity['externalLookupQuery'], '');
      expect(identity['title'], isNull);
      expect(identity['artist'], isNull);
      expect(identity['album'], isNull);
      expect((identity['catalogIdentifiers'] as Map)['status'],
          'not_available_in_local_metadata');
    });
  });
  group('PsychicRhythmWindowAnalyzer', () {
    test('keeps disjoint windows independent and reports their count', () {
      const sampleRate = 8000;
      final windows = [
        DjDecodedPcmWindow(
          pcm: _pulseTrain(
            sampleRate: sampleRate,
            seconds: 8,
            pulsePeriodSeconds: 0.5,
          ),
          sampleRate: sampleRate,
          channels: 2,
          startMs: 0,
        ),
        DjDecodedPcmWindow(
          pcm: _pulseTrain(
            sampleRate: sampleRate,
            seconds: 8,
            pulsePeriodSeconds: 0.5,
          ),
          sampleRate: sampleRate,
          channels: 2,
          startMs: 60000,
        ),
      ];

      final result = PsychicRhythmWindowAnalyzer.analyze(windows);
      expect(result['status'], 'valid');
      expect(result['windowCount'], 2);
      expect(result['validWindowCount'], 2);
      final perWindow = result['windowResults'] as List;
      expect(perWindow.map((item) => item['startMs']).toList(), [0, 60000]);
      final features = result['features'] as Map;
      expect(features['detectedEnvelopeEvents'], greaterThan(0));
      expect(features['medianWithinWindowPulseRateHz'], isNotNull);
    });

    test('preserves rhythm evidence in anti-phase stereo', () {
      const sampleRate = 8000;
      final inPhase = PsychicRhythmWindowAnalyzer.analyze([
        DjDecodedPcmWindow(
          pcm: _pulseTrain(
            sampleRate: sampleRate,
            seconds: 8,
            pulsePeriodSeconds: 0.5,
          ),
          sampleRate: sampleRate,
          channels: 2,
          startMs: 0,
        ),
      ]);
      final antiPhase = PsychicRhythmWindowAnalyzer.analyze([
        DjDecodedPcmWindow(
          pcm: _pulseTrain(
            sampleRate: sampleRate,
            seconds: 8,
            pulsePeriodSeconds: 0.5,
            antiPhase: true,
          ),
          sampleRate: sampleRate,
          channels: 2,
          startMs: 0,
        ),
      ]);
      expect(inPhase['status'], 'valid');
      expect(antiPhase['status'], 'valid');
      final reference = inPhase['features'] as Map;
      final inverted = antiPhase['features'] as Map;
      expect(inverted['onsetDensityHz'], reference['onsetDensityHz']);
      expect(
        inverted['medianWithinWindowPulseRateHz'],
        reference['medianWithinWindowPulseRateHz'],
      );
      expect(inverted['detectedEnvelopeEvents'], reference['detectedEnvelopeEvents']);
    });

    test('abstains when windows are too short for stable frame support', () {
      final result = PsychicRhythmWindowAnalyzer.analyze([
        DjDecodedPcmWindow(
          pcm: Uint8List(1024),
          sampleRate: 8000,
          channels: 2,
          startMs: 0,
        ),
      ]);
      expect(result['status'], 'insufficient_support');
      expect(result['features'], isNull);
    });

    test('returns insufficient signal for silent windows', () {
      final result = PsychicRhythmWindowAnalyzer.analyze([
        DjDecodedPcmWindow(
          pcm: Uint8List(8000 * 2 * 2 * 5),
          sampleRate: 8000,
          channels: 2,
          startMs: 120000,
        ),
      ]);
      expect(result['status'], 'insufficient_signal');
      expect(result['features'], isNull);
    });
  });
}
