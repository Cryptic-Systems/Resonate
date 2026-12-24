import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dj_engine/analysis/dj_pcm_profile_analyzer.dart';
import '../models/song.dart';
import 'audio_effects_bridge.dart';
import 'audio_output_route.dart';
import 'psychic_rhythm_window_analyzer.dart';

/// Background-only bridge to Psychic's native sampled-window track analyzer/cache.
/// It consumes the same distributed PCM windows already decoded for DJ
/// profiling; it never touches the live Media3 audio callback.
class PsychicTrackAnalysisBridge {
  static const MethodChannel _channel =
      MethodChannel('com.aetherion.resonate/media_store');

  /// Shareable, path-free recording identity. Local library IDs and sampled
  /// PCM fingerprints are explicitly not external catalog identifiers.
  static Map<String, dynamic> buildTrackIdentity(
    Song song, {
    required String analysisFingerprint,
  }) {
    final title = song.title.trim();
    final artist = song.artist.trim();
    final album = song.album.trim();
    final hasTitle = title.isNotEmpty && title.toLowerCase() != 'unknown title';
    final hasArtist = artist.isNotEmpty && artist.toLowerCase() != 'unknown artist';
    final hasAlbum = album.isNotEmpty && album.toLowerCase() != 'unknown album';
    final queryParts = <String>[
      if (hasArtist) artist,
      if (hasTitle) title,
      if (hasAlbum) album,
    ];
    return <String, dynamic>{
      'title': hasTitle ? title : null,
      'artist': hasArtist ? artist : null,
      'album': hasAlbum ? album : null,
      'durationMs': song.duration.inMilliseconds > 0
          ? song.duration.inMilliseconds
          : null,
      'localLibraryId': song.id,
      'catalogIdentifiers': <String, dynamic>{
        'isrc': null,
        'musicBrainzRecordingId': null,
        'musicBrainzReleaseId': null,
        'status': 'not_available_in_local_metadata',
      },
      'externalLookupQuery': queryParts.join(' '),
      'metadataCompleteness': {
        'hasTitle': hasTitle,
        'hasArtist': hasArtist,
        'hasAlbum': hasAlbum,
        'hasDuration': song.duration.inMilliseconds > 0,
      },
      'audioRevision': {
        'sampledPcmFingerprint': analysisFingerprint,
        'fingerprintScope': 'internal_sampled_window_revision_not_catalog_match',
      },
      'privacy': {
        'filePathIncluded': false,
        'albumArtUrlIncluded': false,
      },
    };
  }

  static Future<Map<String, dynamic>?> analyze(
    Song song,
    List<DjDecodedPcmWindow> windows, {
    int? mode,
    double? safetyMarginDb,
  }) async {
    if (!Platform.isAndroid || windows.isEmpty) return null;
    final measured = await compute(
      _measurePsychicWindowsInBackground,
      windows,
      debugLabel: 'psychic_pcm_metrics',
    );
    if (measured == null) return null;
    final rms = measured['rms'] as List<double>;
    final peak = measured['peak'] as List<double>;
    final bass = measured['bass'] as List<double>;
    final bandRmsValues = measured['bandRmsValues'] as List<double>;
    final durations = measured['durations'] as List<double>;
    final analysisFingerprint = measured['fingerprint'] as String;
    final trackIdentity = buildTrackIdentity(
      song,
      analysisFingerprint: analysisFingerprint,
    );
    // Tonal diagnostics are an independent, fail-open sampled-frame report.
    // They do not affect the existing track scan, adaptive EQ plan or controls.
    final tonalDiagnostics = await _analyzeTonalWindows(windows);

    final preferences = await SharedPreferences.getInstance();
    final selectedMode = (mode ?? preferences.getInt('psychic_adaptive_eq_mode') ?? 0)
        .clamp(0, 5)
        .toInt();
    final selectedSafetyMarginDb =
        (safetyMarginDb ?? preferences.getDouble('psychic_adaptive_eq_safety_margin_db') ?? 1.0)
            .clamp(0.0, 12.0)
            .toDouble();
    final listenerBassDb = (preferences.getDouble('psychic_listener_bass_db') ?? 0.0).clamp(-3.0, 3.0).toDouble();
    final listenerMidsDb = (preferences.getDouble('psychic_listener_mids_db') ?? 0.0).clamp(-3.0, 3.0).toDouble();
    final listenerTrebleDb = (preferences.getDouble('psychic_listener_treble_db') ?? 0.0).clamp(-3.0, 3.0).toDouble();
    final listenerLoudnessDb = (preferences.getDouble('psychic_listener_loudness_db') ?? 0.0).clamp(-3.0, 3.0).toDouble();
    final customBassPriority = (preferences.getDouble('psychic_custom_priority_bass') ?? 0.5).clamp(0.0, 1.0).toDouble();
    final customMidsPriority = (preferences.getDouble('psychic_custom_priority_mids') ?? 0.5).clamp(0.0, 1.0).toDouble();
    final customTreblePriority = (preferences.getDouble('psychic_custom_priority_treble') ?? 0.5).clamp(0.0, 1.0).toDouble();

    final route = AudioOutputRouteService.instance;
    await route.start();
    final routeIdentity = route.psychicRouteIdentity;
    await AudioEffectsBridge.setLiveDspOutputDeviceContext(
      routeIdentity,
      route.psychicEffectiveDeviceKind,
    );
    final dspStatus = await AudioEffectsBridge.getLiveDspStatus();
    final activeDeckId = dspStatus?['activeDeckId'] as String?;
    final byDeck = dspStatus?['liveMetersByDeck'];
    final activeDeck = byDeck is Map ? byDeck[activeDeckId] : null;
    final activeTrackMatches = activeDeck is Map && activeDeck['songId'] == song.id;
    final availableHeadroomDb = activeTrackMatches
        ? ((activeDeck['adaptiveEqHeadroomBudgetDb'] as num?)?.toDouble() ?? 0)
        : 0.0;

    var fileSizeBytes = 0;
    var modifiedTimeNs = 0;
    try {
      if (!song.filePath.startsWith('content://') &&
          !song.filePath.startsWith('file://')) {
        final stat = await File(song.filePath).stat();
        fileSizeBytes = stat.size;
        modifiedTimeNs = stat.modified.microsecondsSinceEpoch * 1000;
      }
    } catch (_) {
      // MediaStore content URIs retain a stable song id; revision metadata is
      // optional when Android does not expose a filesystem stat.
    }

    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'psychicAnalyzeTrackMetrics',
        {
          'stableId': '${song.id}#${analysisFingerprint}',
          'fileSizeBytes': fileSizeBytes,
          'modifiedTimeNs': modifiedTimeNs,
          'rmsValues': rms,
          'peakValues': peak,
          'bassValues': bass,
          'bandRmsValues': bandRmsValues,
          'durations': durations,
          'detectedDeviceKind': route.psychicDetectedDeviceKind,
          'detectionConfidence': route.psychicDetectionConfidence,
          'hasManualOverride': route.manualPsychicDeviceKind != null,
          'manualDeviceKind': route.manualPsychicDeviceKind ?? 0,
          'routeIdentity': routeIdentity,
          'mode': selectedMode,
          'availableHeadroomDb': availableHeadroomDb.clamp(0.0, 24.0),
          'safetyMarginDb': selectedSafetyMarginDb,
          'listenerBassDb': listenerBassDb,
          'listenerMidsDb': listenerMidsDb,
          'listenerTrebleDb': listenerTrebleDb,
          'listenerLoudnessDb': listenerLoudnessDb,
          'customBassPriority': customBassPriority,
          'customMidsPriority': customMidsPriority,
          'customTreblePriority': customTreblePriority,
        },
      );
      if (raw == null || raw.length < 71) return null;
      final values = raw.map((value) => (value as num).toDouble()).toList();
      final findings = <Map<String, dynamic>>[];
      final findingCount = values[13].round().clamp(0, 6);
      for (var i = 0; i < findingCount; i++) {
        findings.add({
          'trait': values[14 + i * 2].round(),
          'confidence': values[15 + i * 2],
        });
      }
      const centerFrequenciesHz = <double>[
        20, 25, 32, 40, 50, 63, 80, 100, 125, 160,
        200, 250, 315, 400, 500, 630, 800, 1000, 1250, 1600,
        2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000, 20000,
      ];
      final bassCharacter = <String, dynamic>{
        'specialistId': 'bass_character',
        'version': 'bass-character-derived-v1',
        'character': values[62].round(),
        'confidence': values[63],
        'deepBandProminenceDb': values[64],
        'upperBassProminenceDb': values[65],
        'spectralSeparationDb': values[66],
        'crestP90Db': values[67],
        'highCrestSecondsRatio': values[68],
        'evidence': values[69].round(),
        'sufficientData': values[70] >= 0.5,
        'status': values[70] >= 0.5 ? 'derived_measurement' : 'insufficient_support',
        'provenance': 'derived_dsp_proxy',
      };
      final rhythmDiagnostics = PsychicRhythmWindowAnalyzer.analyze(windows);
      final tonalMeasuredWindows = tonalDiagnostics
          ?.where((window) => window['status'] == 'measured')
          .length ?? 0;
      // Shared envelope only reports lifecycle and availability. The original
      // specialist payloads remain separate; no scores or labels are blended.
      final specialistDiagnostics = <String, dynamic>{
        'schemaVersion': 'psychic-specialist-report-0.2.0',
        'trackIdentity': trackIdentity,
        'bass_character': {
          'specialistId': 'bass_character',
          'status': bassCharacter['status'],
          'provenance': bassCharacter['provenance'],
          'report': bassCharacter,
        },
        'rhythm_percussion': {
          'specialistId': 'rhythm_percussion',
          'status': rhythmDiagnostics['status'],
          'provenance': 'signal_proxy',
          'report': rhythmDiagnostics,
        },
        'tonal_harmonic': {
          'specialistId': 'tonal_harmonic',
          'status': tonalDiagnostics == null
              ? 'unavailable'
              : tonalMeasuredWindows > 0 ? 'measured' : 'insufficient_support',
          'provenance': 'dsp_proxy',
          'measuredWindowCount': tonalMeasuredWindows,
          'windowCount': tonalDiagnostics?.length ?? 0,
          'report': tonalDiagnostics,
        },
        'spatial_production': {
          'specialistId': 'spatial_production',
          'status': 'research_only',
          'provenance': 'not_integrated',
          'reason': 'Spatial movement remains research-only because stationary panning and combined confounds can mimic movement cues; no human-validated model is available.',
        },
      };
      final adaptiveEqPlan = <String, dynamic>{
        'valid': values[61] >= 0.5,
        'gainsDb': values.sublist(26, 57),
        'centerFrequenciesHz': centerFrequenciesHz,
        'confidence': values[57],
        'positiveGainSumDb': values[58],
        'availableBoostBudgetDb': values[59],
        'status': values[60].round(),
        'routeIdentity': routeIdentity,
        'deviceKind': route.psychicEffectiveDeviceKind,
        'mode': selectedMode,
        'songId': song.id,
        'analysisFingerprint': analysisFingerprint,
        'fileSizeBytes': fileSizeBytes,
        'modifiedTimeNs': modifiedTimeNs,
      };
      return {
        'engine': 'Psychic',
        'version': '0.6.1',
        'trackIdentity': trackIdentity,
        'cacheHit': values[0] >= 0.5,
        'sampledDurationSeconds': values[1],
        'activeSeconds': values[2],
        'silenceSeconds': values[3],
        'integratedRmsDb': values[4],
        'bassRmsDb': values[5],
        'bassProminenceDb': values[6],
        'samplePeakDb': values[7],
        'meanCrestDb': values[8],
        'crestP90Db': values[9],
        'loudnessRangeDb': values[10],
        'highCrestSecondsRatio': values[11],
        'sufficientData': values[12] >= 0.5,
        'findings': findings,
        'adaptiveEqPlan': adaptiveEqPlan,
        'bassCharacter': bassCharacter,
        'windowCount': rms.length,
        'rhythmDiagnostics': rhythmDiagnostics,
        'tonalDiagnostics': tonalDiagnostics,
        'specialistDiagnostics': specialistDiagnostics,
        'analysisFingerprint': analysisFingerprint,
        'fileSizeBytes': fileSizeBytes,
        'modifiedTimeNs': modifiedTimeNs,
      };
    } on PlatformException catch (error) {
      debugPrint('Psychic background analysis bridge failed: ${error.code} ${error.message}');
      return null;
    } catch (error) {
      debugPrint('Psychic background analysis bridge failed: $error');
      return null;
    }
  }


  static Future<List<Map<String, dynamic>>?> _analyzeTonalWindows(
    List<DjDecodedPcmWindow> windows,
  ) async {
    if (!Platform.isAndroid || windows.isEmpty) return null;
    final selected = windows.take(8).toList(growable: false);
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'psychicAnalyzeTonalWindows',
        {
          'pcmWindows': selected.map((window) => window.pcm).toList(),
          'sampleRates': selected.map((window) => window.sampleRate).toList(),
          'channels': selected.map((window) => window.channels).toList(),
          'startsMs': selected.map((window) => window.startMs).toList(),
        },
      );
      const recordSize = 158;
      if (raw == null || raw.length != selected.length * recordSize) {
        return null;
      }
      double number(int index) => (raw[index] as num).toDouble();
      String tonalityStatus(int status) {
        switch (status) {
          case 0: return 'valid';
          case 1: return 'insufficient_resolution';
          case 2: return 'insufficient_bins';
          case 3: return 'silence_or_below_floor';
          case 4: return 'invalid_input';
          case 5: return 'numerical_failure';
          case 6: return 'not_observable';
          default: return 'invalid_status';
        }
      }
      String harmonicityStatus(int status) {
        switch (status) {
          case 0: return 'valid';
          case 1: return 'insufficient_bins';
          case 2: return 'insufficient_peaks';
          case 3: return 'insufficient_harmonics';
          case 4: return 'silence_or_below_floor';
          case 5: return 'invalid_input';
          case 6: return 'numerical_failure';
          case 7: return 'not_observable';
          case 8: return 'insufficient_support';
          default: return 'invalid_status';
        }
      }

      return List<Map<String, dynamic>>.generate(selected.length, (windowIndex) {
        final base = windowIndex * recordSize;
        final valid = number(base) >= 0.5;
        final harmonicStatus = number(base + 8).round();
        final bands = List<Map<String, dynamic>>.generate(24, (bandIndex) {
          final offset = base + 14 + bandIndex * 6;
          final status = number(offset).round();
          final supported = status == 0;
          return {
            'bandIndex': bandIndex,
            'status': tonalityStatus(status),
            'validBinCount': number(offset + 1).round(),
            'partialSpectralFlatness': supported ? number(offset + 2) : null,
            'peakProminenceDb': supported ? number(offset + 3) : null,
            'peakEnergyConcentration': supported ? number(offset + 4) : null,
            'peakFrequencyHz': supported ? number(offset + 5) : null,
          };
        });
        return {
          'specialistId': 'tonal_harmonic',
          'version': 'tonal-pcm-window-v1',
          'scope': 'sampled_frame',
          'provenance': 'dsp_proxy',
          'windowIndex': number(base + 1).round(),
          'status': valid
              ? 'measured'
              : harmonicStatus == 8
                  ? 'insufficient_support'
                  : 'not_observable',
          'frameStartSeconds': number(base + 2),
          'frameEndSeconds': number(base + 3),
          'sampleRateHz': number(base + 4),
          'fftSize': number(base + 5).round(),
          'hopSize': number(base + 6).round(),
          'channelCount': number(base + 7).round(),
          'windowFunction': 'hann_symmetric_n_minus_one',
          'psdNormalization': 'one_sided_power_per_hz_window_energy',
          'channelPowerAveraged': true,
          'harmonicity': {
            'status': harmonicityStatus(harmonicStatus),
            'candidateFundamentalHz':
                harmonicStatus == 0 ? number(base + 9) : null,
            'harmonicPeakPowerFraction':
                harmonicStatus == 0 ? number(base + 10) : null,
            'detectedPeakCount': number(base + 11).round(),
            'matchedHarmonicCount': number(base + 12).round(),
            'maximumHarmonicIndex': number(base + 13).round(),
          },
          'barkBands': bands,
        };
      }, growable: false);
    } catch (error) {
      debugPrint('Psychic Tonal diagnostics unavailable: $error');
      return null;
    }
  }

  static Future<Map<String, int>> cacheStats() async {
    if (!Platform.isAndroid) return const {};
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'psychicTrackCacheStats',
      );
      if (raw == null || raw.length < 5) return const {};
      return {
        'entries': (raw[0] as num).toInt(),
        'capacity': (raw[1] as num).toInt(),
        'hits': (raw[2] as num).toInt(),
        'misses': (raw[3] as num).toInt(),
        'invalidationsAndEvictions': (raw[4] as num).toInt(),
      };
    } catch (error) {
      debugPrint('Psychic cache stats unavailable: $error');
      return const {};
    }
  }
}


/// Performs the per-sample Psychic feature reductions off the UI isolate.
/// The returned primitive lists are passed to the native Psychic cache bridge.
Map<String, dynamic>? _measurePsychicWindowsInBackground(
  List<DjDecodedPcmWindow> windows,
) {
  final rms = <double>[];
  final peak = <double>[];
  final bass = <double>[];
  final bandRmsValues = <double>[];
  final durations = <double>[];
  const bandCentersHz = <double>[50, 100, 200, 400, 800, 1600, 3200, 6400];
  const q = 0.7071067811865476;

  // Windows can overlap (for example, the opening and closing 8-second
  // samples of a short track). Process them in timeline order and only count
  // samples not already represented by an earlier window.
  final orderedWindows = [...windows]
    ..sort((a, b) => a.startMs.compareTo(b.startMs));
  var fingerprint = 0x14650fb0739d0383;
  const fingerprintMask = 0x7fffffffffffffff;
  void mixFingerprintInt(int value) {
    for (var shift = 0; shift < 32; shift += 8) {
      fingerprint = ((fingerprint ^ ((value >> shift) & 0xff)) *
              0x100000001b3) &
          fingerprintMask;
    }
  }
  for (final window in orderedWindows) {
    mixFingerprintInt(window.startMs);
    mixFingerprintInt(window.sampleRate.round());
    mixFingerprintInt(window.channels);
    for (final byte in window.pcm) {
      fingerprint = ((fingerprint ^ byte) * 0x100000001b3) &
          fingerprintMask;
    }
  }
  final fingerprintHex = fingerprint.toRadixString(16).padLeft(16, '0');
  var coveredUntilMs = 0;
  for (final window in orderedWindows) {
    // The highest Psychic feature band is centered at 6.4 kHz. Do not
    // clamp that filter to a lower Nyquist-safe frequency and then label it
    // as 6.4 kHz: skip windows that cannot represent every requested band.
    if (window.sampleRate < (6400 / 0.45) ||
        window.channels < 1 ||
        window.channels > 8 ||
        window.startMs < 0) {
      continue;
    }
    final frameBytes = window.channels * 2;
    final frames = window.pcm.length ~/ frameBytes;
    if (frames < 4) continue;
    final uniqueStartMs = math.max(window.startMs, coveredUntilMs);
    final skippedFrames = ((uniqueStartMs - window.startMs) *
            window.sampleRate / 1000)
        .ceil()
        .clamp(0, frames)
        .toInt();
    final uniqueFrames = frames - skippedFrames;
    if (uniqueFrames <= 0) continue;
    final data = ByteData.sublistView(window.pcm);
    final filterState = List<double>.filled(window.channels, 0);
    final alpha = math.exp(-2 * math.pi * 120 / window.sampleRate);
    final bandCoefficients = <List<double>>[];
    for (final requestedHz in bandCentersHz) {
      final hz = requestedHz;
      final w = 2 * math.pi * hz / window.sampleRate;
      final cosine = math.cos(w);
      final bandAlpha = math.sin(w) / (2 * q);
      final a0 = 1 + bandAlpha;
      bandCoefficients.add([
        bandAlpha / a0,
        0,
        -bandAlpha / a0,
        -2 * cosine / a0,
        (1 - bandAlpha) / a0,
      ]);
    }
    final bandZ1 = List.generate(
      bandCentersHz.length,
      (_) => List<double>.filled(window.channels, 0),
    );
    final bandZ2 = List.generate(
      bandCentersHz.length,
      (_) => List<double>.filled(window.channels, 0),
    );
    final bandSquareSums = List<double>.filled(bandCentersHz.length, 0);
    var squareSum = 0.0;
    var bassSquareSum = 0.0;
    var samplePeak = 0.0;
    var sampleCount = 0;

    for (var frame = 0; frame < frames; frame++) {
      for (var channel = 0; channel < window.channels; channel++) {
        final sample = data.getInt16(
              frame * frameBytes + channel * 2,
              Endian.little,
            ) /
            32768.0;
        final low =
            (1 - alpha) * sample + alpha * filterState[channel];
        filterState[channel] = low;
        for (var band = 0; band < bandCentersHz.length; band++) {
          final c = bandCoefficients[band];
          final y = c[0] * sample + bandZ1[band][channel];
          bandZ1[band][channel] =
              c[1] * sample - c[3] * y + bandZ2[band][channel];
          bandZ2[band][channel] = c[2] * sample - c[4] * y;
          if (frame >= skippedFrames) bandSquareSums[band] += y * y;
        }
        if (frame >= skippedFrames) {
          squareSum += sample * sample;
          samplePeak = math.max(samplePeak, sample.abs());
          bassSquareSum += low * low;
          sampleCount++;
        }
      }
    }
    if (sampleCount == 0) continue;
    double toDb(double power) =>
        power > 1e-24 ? 10 * math.log(power) / math.ln10 : -120;
    rms.add(toDb(squareSum / sampleCount));
    peak.add(samplePeak > 1e-12
        ? 20 * math.log(samplePeak) / math.ln10
        : -120);
    bass.add(toDb(bassSquareSum / sampleCount));
    for (final sum in bandSquareSums) {
      bandRmsValues.add(toDb(sum / sampleCount));
    }
    final uniqueDuration = uniqueFrames / window.sampleRate;
    durations.add(uniqueDuration);
    coveredUntilMs = math.max(
      coveredUntilMs,
      window.startMs + (frames * 1000 / window.sampleRate).round(),
    );
  }
  if (rms.isEmpty) return null;
  return {
    'rms': rms,
    'peak': peak,
    'bass': bass,
    'bandRmsValues': bandRmsValues,
    'durations': durations,
    'fingerprint': fingerprintHex,
  };
}
