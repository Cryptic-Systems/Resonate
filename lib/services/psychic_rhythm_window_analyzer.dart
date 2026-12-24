import 'dart:math' as math;
import 'dart:typed_data';

import '../dj_engine/analysis/dj_pcm_profile_analyzer.dart';

/// Offline Rhythm specialist adapter for timestamped PCM windows.
///
/// Every decoded window is analyzed independently. No samples are concatenated,
/// and no envelope or autocorrelation state crosses an unobserved timeline gap.
class PsychicRhythmWindowAnalyzer {
  static const int _frameSize = 1024;
  static const int _hopSize = 256;

  static Map<String, dynamic> analyze(List<DjDecodedPcmWindow> windows) {
    final results = <Map<String, dynamic>>[];
    for (final window in windows) {
      final result = _analyzeWindow(window);
      if (result != null) results.add(result);
    }
    if (results.isEmpty) {
      return {
        'schemaVersion': 'rhythm-window-diagnostics-0.1.0',
        'status': 'insufficient_support',
        'windowCount': 0,
        'validWindowCount': 0,
        'features': null,
        'measurementNotes': _notes,
      };
    }

    final valid = results.where((r) => r['status'] == 'valid').toList();
    if (valid.isEmpty) {
      return {
        'schemaVersion': 'rhythm-window-diagnostics-0.1.0',
        'status': results.any((r) => r['status'] == 'silence')
            ? 'insufficient_signal'
            : 'insufficient_support',
        'windowCount': results.length,
        'validWindowCount': 0,
        'features': null,
        'windowResults': results,
        'measurementNotes': _notes,
      };
    }

    double weighted(String key) {
      var total = 0.0;
      var weight = 0.0;
      for (final item in valid) {
        final duration = item['durationSeconds'] as double;
        final value = item[key] as double?;
        if (value != null && value.isFinite) {
          total += value * duration;
          weight += duration;
        }
      }
      return weight > 0 ? total / weight : 0.0;
    }

    final pulseRates = valid
        .map((r) => r['pulseRateHz'] as double?)
        .whereType<double>()
        .where((v) => v.isFinite && v > 0)
        .toList()
      ..sort();
    final medianPulseRate = pulseRates.isEmpty
        ? null
        : pulseRates[pulseRates.length ~/ 2];
    return {
      'schemaVersion': 'rhythm-window-diagnostics-0.1.0',
      'status': 'valid',
      'windowCount': results.length,
      'validWindowCount': valid.length,
      'features': {
        'onsetDensityHz': weighted('onsetDensityHz'),
        'onsetStrengthPeak': valid
            .map((r) => r['onsetStrengthPeak'] as double)
            .fold<double>(0, (a, b) => math.max(a, b).toDouble()),
        'envelopeRmsCv': weighted('envelopeRmsCv'),
        'pulsePeriodicity': weighted('pulsePeriodicity'),
        // This is the median of independently estimated within-window rates;
        // it is not computed across gaps and is not a BPM/beat-grid claim.
        'medianWithinWindowPulseRateHz': medianPulseRate,
        'detectedEnvelopeEvents': valid.fold<int>(
            0, (sum, r) => sum + (r['detectedEnvelopeEvents'] as int)),
        'analyzedDurationSeconds': valid.fold<double>(
            0, (sum, r) => sum + (r['durationSeconds'] as double)),
      },
      'windowResults': results,
      'measurementNotes': _notes,
    };
  }

  static const List<String> _notes = [
    'Each PCM window is analyzed independently; no temporal state crosses gaps.',
    'Onset and periodicity values use channel-power-averaged RMS envelopes; they are diagnostic proxies.',
    'Median pulse rate is a within-window estimate, not beat tracking or BPM.',
    'No instrument, genre, percussion identity, or perceptual dominance is inferred.',
    'No calibrated confidence or human-labelled ground truth is available.',
  ];

  static Map<String, dynamic>? _analyzeWindow(DjDecodedPcmWindow window) {
    if (window.sampleRate < 8000 ||
        window.channels < 1 ||
        window.channels > 8 ||
        window.startMs < 0) {
      return null;
    }
    final frameBytes = window.channels * 2;
    final frameCount = window.pcm.length ~/ frameBytes;
    if (frameCount < _frameSize * 4) return null;

    final data = ByteData.sublistView(window.pcm);
    final envelope = <double>[];
    for (var start = 0;
        start + _frameSize <= frameCount;
        start += _hopSize) {
      var sumSquares = 0.0;
      for (var frame = start; frame < start + _frameSize; frame++) {
        for (var channel = 0; channel < window.channels; channel++) {
          final sample = data.getInt16(
                frame * frameBytes + channel * 2,
                Endian.little,
              ) /
              32768.0;
          sumSquares += sample * sample;
        }
      }
      // Average channel power before taking the square root. A sample-domain
      // mono downmix would erase perfectly anti-phase stereo content and make
      // the Rhythm diagnostics falsely report silence.
      envelope.add(math.sqrt(sumSquares / (_frameSize * window.channels)));
    }

    final peak = envelope.fold<double>(0, (a, b) => math.max(a, b).toDouble());
    final duration = frameCount / window.sampleRate;
    if (peak <= 1e-9) {
      return {
        'status': 'silence',
        'startMs': window.startMs,
        'durationSeconds': duration,
      };
    }

    final onset = List<double>.filled(envelope.length, 0);
    var onsetPeak = 0.0;
    for (var i = 1; i < envelope.length; i++) {
      onset[i] = math.max(0.0, envelope[i] - envelope[i - 1]).toDouble();
      onsetPeak = math.max(onsetPeak, onset[i]).toDouble();
    }
    if (onsetPeak <= 1e-12) {
      return {
        'status': 'no_onset_evidence',
        'startMs': window.startMs,
        'durationSeconds': duration,
      };
    }

    final refractory = math.max(
      1,
      (0.080 * window.sampleRate / _hopSize).round(),
    ).toInt();
    final events = <int>[];
    var lastEvent = -refractory;
    for (var i = 1; i < onset.length - 1; i++) {
      final normalized = onset[i] / onsetPeak;
      if (normalized >= 0.20 &&
          normalized >= onset[i - 1] / onsetPeak &&
          normalized > onset[i + 1] / onsetPeak &&
          i - lastEvent >= refractory) {
        events.add(i);
        lastEvent = i;
      }
    }

    final mean = envelope.reduce((a, b) => a + b) / envelope.length;
    final variance = envelope
            .map((v) => (v - mean) * (v - mean))
            .reduce((a, b) => a + b) /
        envelope.length;
    final frameRate = window.sampleRate / _hopSize;
    final minLag = math.max(1, (frameRate / 4.0).ceil()).toInt();
    final maxLag = math.min(
      envelope.length - 2,
      (frameRate / 0.5).floor(),
    ).toInt();
    var bestStrength = 0.0;
    int? bestLag;
    final onsetMean = onset.reduce((a, b) => a + b) / onset.length;
    final centered = onset.map((v) => v - onsetMean).toList();
    final denominator = centered.fold<double>(0, (s, v) => s + v * v);
    if (maxLag >= minLag && denominator > 1e-15) {
      for (var lag = minLag; lag <= maxLag; lag++) {
        var numerator = 0.0;
        for (var i = lag; i < centered.length; i++) {
          numerator += centered[i] * centered[i - lag];
        }
        final strength = numerator / denominator;
        if (strength > bestStrength) {
          bestStrength = strength;
          bestLag = lag;
        }
      }
    }
    return {
      'status': 'valid',
      'startMs': window.startMs,
      'durationSeconds': duration,
      'onsetDensityHz': events.length / duration,
      'onsetStrengthPeak': onsetPeak,
      'envelopeRmsCv': math.sqrt(variance) / math.max(mean, 1e-12),
      'pulsePeriodicity': bestStrength.clamp(0.0, 1.0).toDouble(),
      'pulseRateHz': bestLag == null ? null : frameRate / bestLag,
      'detectedEnvelopeEvents': events.length,
    };
  }
}
