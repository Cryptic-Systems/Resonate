import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonate/dj_engine/dj_engine.dart';
import 'package:resonate/services/dj_pcm_features.dart';

class _FixedFeatureAnalyzer extends DjPcmFeatureAnalyzer {
  final DjPcmFeatures result;
  const _FixedFeatureAnalyzer(this.result);

  @override
  DjPcmFeatures analyze(
    Uint8List pcm,
    int sampleRate,
    int channels, {
    String windowRole = 'start',
  }) => result;
}

void main() {
  test('profile key is usable only with valid root mode and finite confidence', () {
    const valid = DjTrackProfile(
      songId: 'valid-key',
      keyRoot: 9,
      keyMode: 'minor',
      keyConfidence: 0.72,
    );
    expect(valid.hasKey, isTrue);

    for (final confidence in <double>[
      0.0,
      0.34,
      double.nan,
      double.infinity,
      1.01,
    ]) {
      final profile = DjTrackProfile(
        songId: 'invalid-key',
        keyRoot: 9,
        keyMode: 'minor',
        keyConfidence: confidence,
      );
      expect(profile.hasKey, isFalse, reason: 'confidence=$confidence');
    }

    const invalidMode = DjTrackProfile(
      songId: 'invalid-mode',
      keyRoot: 9,
      keyMode: 'unknown',
      keyConfidence: 0.9,
    );
    const invalidRoot = DjTrackProfile(
      songId: 'invalid-root',
      keyRoot: 12,
      keyMode: 'major',
      keyConfidence: 0.9,
    );
    expect(invalidMode.hasKey, isFalse);
    expect(invalidRoot.hasKey, isFalse);
  });

  test('section confidence is independent from key confidence', () {
    const features = _FixedFeatureAnalyzer(DjPcmFeatures(
      keyRoot: 7,
      keyMode: 'major',
      keyConfidence: 0.95,
      sectionHint: 'drop',
      bodyEnergy: 4000,
    ));
    final profile = DjPcmProfileAnalyzer(features: features).analyze(
      songId: 'separate-section-confidence',
      durationMs: 10000,
      windows: [
        DjDecodedPcmWindow(
          pcm: Uint8List(8000 * 2),
          sampleRate: 8000,
          channels: 1,
          startMs: 0,
          role: 'start',
        ),
      ],
    );

    expect(profile.keyConfidence, closeTo(0.95, 0.001));
    expect(profile.sections, hasLength(1));
    expect(profile.sections.single.type, DjSectionType.drop);
    expect(profile.sections.single.confidence, 0.55);
  });

  test('beat periodicity alone never fabricates bar or phrase boundaries', () {
    const features = _FixedFeatureAnalyzer(DjPcmFeatures(
      beatMs: [0, 500, 1000, 1500, 2000, 2500, 3000, 3500, 4000],
      beatConfidence: 0.92,
      beatPhaseStability: 0.9,
      // Even an upstream confidence value cannot turn periodic beats into
      // meter evidence when no independently observed downbeats exist.
      downbeatConfidence: 0.9,
    ));
    final profile = DjPcmProfileAnalyzer(features: features).analyze(
      songId: 'no-fabricated-phrases',
      durationMs: 10000,
      windows: [
        DjDecodedPcmWindow(
          pcm: Uint8List(8000 * 2),
          sampleRate: 8000,
          channels: 1,
          startMs: 0,
          role: 'start',
        ),
      ],
    );

    expect(profile.beatGrid.beatMs, isNotEmpty);
    expect(profile.beatGrid.downbeatMs, isEmpty);
    expect(profile.beatGrid.downbeatConfidence, 0);
    expect(profile.beatGrid.barConfidence, 0);
    expect(profile.beatGrid.phraseConfidence, 0);
  });

  test('profile preserves independently measured recurring downbeat evidence', () {
    const features = _FixedFeatureAnalyzer(DjPcmFeatures(
      beatMs: [0, 500, 1000, 1500, 2000, 2500, 3000, 3500, 4000],
      beatConfidence: 0.92,
      beatPhaseStability: 0.9,
      downbeatMs: [0, 2000, 4000],
      downbeatConfidence: 0.72,
      barConfidence: 0.70,
      phraseConfidence: 0.62,
    ));
    final profile = DjPcmProfileAnalyzer(features: features).analyze(
      songId: 'measured-meter',
      durationMs: 10000,
      windows: [
        DjDecodedPcmWindow(
          pcm: Uint8List(8000 * 2),
          sampleRate: 8000,
          channels: 1,
          startMs: 1000,
          role: 'start',
        ),
      ],
    );

    expect(profile.beatGrid.downbeatMs, [1000, 3000, 5000]);
    expect(profile.beatGrid.downbeatConfidence, closeTo(0.72, 0.001));
    expect(profile.beatGrid.barConfidence, closeTo(0.70, 0.001));
    expect(profile.beatGrid.phraseConfidence, closeTo(0.62, 0.001));
  });

  test('PCM profile analyzer is codec-agnostic at the decoded PCM boundary', () {
    final analyzer = const DjPcmProfileAnalyzer();
    final profile = analyzer.analyze(
      songId: 'pcm-test',
      durationMs: 120000,
      windows: [
        DjDecodedPcmWindow(
          pcm: Uint8List(44100 * 2),
          sampleRate: 44100,
          channels: 1,
          startMs: 0,
          role: 'start',
        ),
      ],
    );

    expect(profile.songId, 'pcm-test');
    expect(profile.durationMs, 120000);
    expect(profile.hasTempo, isFalse);
    expect(profile.hasKey, isFalse);
  });

  test('empty PCM windows produce a safe profile instead of throwing', () {
    final profile = const DjPcmProfileAnalyzer().analyze(
      songId: 'empty',
      durationMs: 180000,
      windows: const [],
    );

    expect(profile.hasTempo, isFalse);
    expect(profile.hasKey, isFalse);
    expect(profile.analysisConfidence, 0);
  });

  test('PCM analyzer persists a sustained near-silent outro from measured frames', () {
    const sampleRate = 11025;
    Uint8List pcmWithAmplitude(double amplitude) {
      final bytes = ByteData(sampleRate * 10 * 2);
      final sample = (32767 * amplitude).round();
      for (var i = 0; i < sampleRate * 10; i++) {
        bytes.setInt16(i * 2, sample, Endian.little);
      }
      return bytes.buffer.asUint8List();
    }

    final profile = const DjPcmProfileAnalyzer().analyze(
      songId: 'silence-tail',
      durationMs: 180000,
      windows: [
        DjDecodedPcmWindow(
          pcm: pcmWithAmplitude(0.12),
          sampleRate: sampleRate,
          channels: 1,
          startMs: 0,
          role: 'start',
        ),
        DjDecodedPcmWindow(
          pcm: pcmWithAmplitude(0.12),
          sampleRate: sampleRate,
          channels: 1,
          startMs: 60000,
          role: 'mid',
        ),
        DjDecodedPcmWindow(
          pcm: pcmWithAmplitude(0.00001),
          sampleRate: sampleRate,
          channels: 1,
          startMs: 120000,
          role: 'end',
        ),
      ],
    );

    expect(profile.silenceRegions, hasLength(1));
    expect(profile.silenceRegions.single.startMs, 120000);
    expect(profile.silenceRegions.single.durationMs, greaterThanOrEqualTo(2000));
    expect(profile.silenceRegions.single.confidence, greaterThan(0.6));
  });

  test('PCM analyzer does not bridge sparse windows when building silence evidence', () {
    const sampleRate = 11025;
    Uint8List pcmWithAmplitude(double amplitude) {
      final bytes = ByteData(sampleRate * 10 * 2);
      final sample = (32767 * amplitude).round();
      for (var i = 0; i < sampleRate * 10; i++) {
        bytes.setInt16(i * 2, sample, Endian.little);
      }
      return bytes.buffer.asUint8List();
    }

    final profile = const DjPcmProfileAnalyzer().analyze(
      songId: 'sparse-silence',
      durationMs: 180000,
      windows: [
        DjDecodedPcmWindow(
          pcm: pcmWithAmplitude(0.12), sampleRate: sampleRate,
          channels: 1, startMs: 0, role: 'start',
        ),
        DjDecodedPcmWindow(
          pcm: pcmWithAmplitude(0.00001), sampleRate: sampleRate,
          channels: 1, startMs: 120000, role: 'end',
        ),
      ],
    );

    // The measured end window is genuinely silent, but the missing interval
    // before it must not be counted as part of that silence.
    expect(profile.silenceRegions, hasLength(1));
    expect(profile.silenceRegions.single.startMs, 120000);
    expect(profile.silenceRegions.single.endMs, lessThanOrEqualTo(130000));
  });

  test('decoded PCM produces measured peak true-peak RMS crest and bass metrics', () {
    const sampleRate = 48000;
    const amplitude = 0.5;
    final pcm = ByteData(sampleRate * 2);
    for (var i = 0; i < sampleRate; i++) {
      final sample = (math.sin(2 * math.pi * 60 * i / sampleRate) * amplitude * 32767).round();
      pcm.setInt16(i * 2, sample, Endian.little);
    }
    final profile = const DjPcmProfileAnalyzer().analyze(
      songId: 'dsp-levels',
      durationMs: 1000,
      windows: [
        DjDecodedPcmWindow(
          pcm: pcm.buffer.asUint8List(),
          sampleRate: sampleRate,
          channels: 1,
          startMs: 0,
          role: 'mid',
        ),
      ],
      maxSafeBassDb: 5.25,
    );
    final metrics = profile.dspAnalysis;
    expect(metrics.isMeasured, isTrue);
    expect(metrics.isValid, isTrue);
    expect(metrics.maxSafeBassDb, 5.25);
    expect(metrics.samplePeakDb, closeTo(-6.02, 0.15));
    expect(metrics.truePeakDb, greaterThanOrEqualTo(metrics.samplePeakDb));
    expect(metrics.rmsDb, closeTo(-9.03, 0.2));
    expect(metrics.crestDb, closeTo(3.01, 0.25));
    expect(metrics.bassEnergyDb, greaterThan(-12));
    expect(metrics.bassEnergyDb, lessThan(-5));
  });

  test('digital silence has finite floor metrics and never creates NaN', () {
    const sampleRate = 16000;
    final profile = const DjPcmProfileAnalyzer().analyze(
      songId: 'dsp-silence',
      durationMs: 1000,
      windows: [
        DjDecodedPcmWindow(
          pcm: Uint8List(sampleRate * 2),
          sampleRate: sampleRate,
          channels: 1,
          startMs: 0,
        ),
      ],
    );
    expect(profile.dspAnalysis.isValid, isTrue);
    expect(profile.dspAnalysis.samplePeakDb, -160);
    expect(profile.dspAnalysis.rmsDb, -160);
    expect(profile.dspAnalysis.bassEnergyDb, -160);
  });

  test('waveform envelopes retain real sampled windows and leave gaps unfilled', () {
    const sampleRate = 8000;
    Uint8List pcmWithAmplitude(double amplitude) {
      final bytes = ByteData(sampleRate * 2);
      final sample = (32767 * amplitude).round();
      for (var i = 0; i < sampleRate; i++) {
        bytes.setInt16(i * 2, sample, Endian.little);
      }
      return bytes.buffer.asUint8List();
    }

    final profile = const DjPcmProfileAnalyzer().analyze(
      songId: 'waveform-slices',
      durationMs: 60000,
      windows: [
        DjDecodedPcmWindow(
          pcm: pcmWithAmplitude(0.25),
          sampleRate: sampleRate,
          channels: 1,
          startMs: 5000,
        ),
        DjDecodedPcmWindow(
          pcm: pcmWithAmplitude(0.75),
          sampleRate: sampleRate,
          channels: 1,
          startMs: 40000,
        ),
      ],
    );

    expect(profile.waveformSegments, hasLength(2));
    expect(profile.waveformSegments[0].startMs, 5000);
    expect(profile.waveformSegments[0].endMs, 6000);
    expect(profile.waveformSegments[1].startMs, 40000);
    expect(profile.waveformSegments[1].endMs, 41000);
    expect(profile.waveformSegments[0].peaks, hasLength(192));
    expect(profile.waveformSegments[0].peaks.first, closeTo(0.25, 0.001));
    expect(profile.waveformSegments[1].peaks.first, closeTo(0.75, 0.001));
    expect(profile.waveformSegments.every((segment) =>
        segment.peaks.every((peak) => peak >= 0 && peak <= 1)), isTrue);
  });

  test('waveform analysis clamps the final segment to track duration', () {
    const sampleRate = 8000;
    final pcm = Uint8List(sampleRate * 2);
    final profile = const DjPcmProfileAnalyzer().analyze(
      songId: 'waveform-end',
      durationMs: 10500,
      windows: [
        DjDecodedPcmWindow(
          pcm: pcm,
          sampleRate: sampleRate,
          channels: 1,
          startMs: 10000,
        ),
      ],
    );
    expect(profile.waveformSegments.single.startMs, 10000);
    expect(profile.waveformSegments.single.endMs, 10500);
  });

  test('decoded PCM contributes real spectral profile data', () {
    const sampleRate = 11025;
    final pcm = ByteData(sampleRate * 2);
    for (var i = 0; i < sampleRate; i++) {
      final sample = (math.sin(2 * math.pi * 440 * i / sampleRate) * 12000).round();
      pcm.setInt16(i * 2, sample, Endian.little);
    }
    final profile = const DjPcmProfileAnalyzer().analyze(
      songId: 'tone',
      durationMs: 1000,
      windows: [
        DjDecodedPcmWindow(
          pcm: pcm.buffer.asUint8List(),
          sampleRate: sampleRate,
          channels: 1,
          startMs: 0,
          role: 'mid',
        ),
      ],
    );
    expect(profile.spectrum.confidence, greaterThan(0));
    expect(profile.spectrum.mids, greaterThan(profile.spectrum.bass));
    expect(profile.spectrum.spectralFlux, greaterThanOrEqualTo(0));
  });

}