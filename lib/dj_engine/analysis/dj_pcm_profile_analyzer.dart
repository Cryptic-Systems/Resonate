import 'dart:math' as math;
import 'dart:typed_data';

import '../../services/dj_pcm_bpm.dart';
import '../../services/dj_pcm_features.dart';
import '../core/dj_types.dart';
import 'dj_silence_detector.dart';

/// Decoded PCM window. Codec decoding stays outside the DJ engine.
class DjDecodedPcmWindow {
  final Uint8List pcm;
  final int sampleRate;
  final int channels;
  final int startMs;
  final String role;

  const DjDecodedPcmWindow({
    required this.pcm,
    required this.sampleRate,
    required this.channels,
    required this.startMs,
    this.role = 'mid',
  });
}

/// Aggregates multiple PCM windows so BPM/key/structure are not trusted from
/// one arbitrary part of a track. Analysis failure never blocks playback.
class DjPcmProfileAnalyzer {
  final DjPcmBpmAnalyzer _bpm;
  final DjPcmFeatureAnalyzer _features;
  final DjSilenceDetector _silenceDetector;

  const DjPcmProfileAnalyzer({
    DjPcmBpmAnalyzer bpm = const DjPcmBpmAnalyzer(),
    DjPcmFeatureAnalyzer features = const DjPcmFeatureAnalyzer(),
    DjSilenceDetector silenceDetector = const DjSilenceDetector(),
  }) : _bpm = bpm,
       _features = features,
       _silenceDetector = silenceDetector;

  DjTrackProfile analyze({
    required String songId,
    required int durationMs,
    required List<DjDecodedPcmWindow> windows,
    String? fingerprint,
    double? maxSafeBassDb,
    int analysisVersion = 1,
  }) {
    if (windows.isEmpty || durationMs <= 0) {
      return DjTrackProfile(
        songId: songId,
        durationMs: durationMs,
        fingerprint: fingerprint,
        analysisVersion: analysisVersion,
      );
    }

    final bpmSamples = <_BpmSample>[];
    final featureSamples = <_FeatureSample>[];
    final rmsSamples = _extractRmsSamples(windows, durationMs);
    final measured = _measureDspAnalysis(windows);
    final safeBass = maxSafeBassDb != null &&
            maxSafeBassDb.isFinite &&
            maxSafeBassDb >= 0 &&
            maxSafeBassDb <= 18
        ? maxSafeBassDb
        : null;
    final dspAnalysis = DspAnalysisMetrics(
      samplePeakDb: measured.samplePeakDb,
      truePeakDb: measured.truePeakDb,
      rmsDb: measured.rmsDb,
      crestDb: measured.crestDb,
      bassEnergyDb: measured.bassEnergyDb,
      maxSafeBassDb: safeBass,
    );
    final waveformSegments = _buildWaveformSegments(windows, durationMs);
    final detectedSilence = _silenceDetector.detect(
      rmsSamples,
      durationMs: durationMs,
    ).map((region) => DjSilenceRegion(
      startMs: region.startMs,
      endMs: region.endMs,
      minimumDbfs: region.minimumDbfs,
      confidence: region.confidence,
    )).toList(growable: false);

    for (final window in windows) {
      final bpm = _bpm.estimateFromPcm16(
        window.pcm,
        window.sampleRate,
        window.channels,
        sourceConfidence: window.role == 'mid' ? 0.44 : 0.48,
      );
      if (bpm != null) bpmSamples.add(_BpmSample(window, bpm));

      final features = _features.analyze(
        window.pcm,
        window.sampleRate,
        window.channels,
        windowRole: window.role,
      );
      if (features.keyConfidence > 0 ||
          features.headEnergy != null ||
          features.bodyEnergy != null ||
          features.peakEnergy != null ||
          features.introHintMs != null ||
          features.outroHintMs != null ||
          features.spectralCentroid > 0 ||
          features.bassEnergy > 0 ||
          features.beatMs.isNotEmpty) {
        featureSamples.add(_FeatureSample(window, features));
      }
    }

    final tempo = _aggregateTempo(bpmSamples);
    final beatEvidence = _aggregateBeatEvidence(featureSamples);
    final beatPositions = _aggregateBeats(bpmSamples, featureSamples, durationMs);
    final key = _aggregateKey(featureSamples);
    final harmonicChanges = _detectHarmonicChanges(featureSamples);
    final energy = _buildEnergyCurve(durationMs, bpmSamples, featureSamples);
    final sections = _buildSections(durationMs, featureSamples);
    final markers = _buildMarkers(durationMs, featureSamples, sections, beatPositions);

    final energyConfidence = energy.isEmpty ? 0.0 : 0.65;
    final structureConfidence = featureSamples.isEmpty ? 0.0 : 0.65;
    final tempoConfidence = beatEvidence.hasEvidence
        ? (tempo.confidence * 0.58 + beatEvidence.confidence * 0.42)
            .clamp(0.0, 0.95)
            .toDouble()
        : tempo.confidence;
    final confidence = _overallConfidence(
      tempoConfidence,
      key.confidence,
      energyConfidence,
      structureConfidence,
    );

    final meanEnergy = energy.isEmpty
        ? 0.5
        : energy.fold<double>(0, (s, p) => s + p.value) / energy.length;
    final meanLoudness = energy.isEmpty
        ? 0.5
        : energy.fold<double>(0, (s, p) => s + p.loudness) / energy.length;
    final spectrum = _aggregateSpectrum(featureSamples);
    final downbeat = _aggregateDownbeatEvidence(featureSamples);

    return DjTrackProfile(
      songId: songId,
      durationMs: durationMs,
      fingerprint: fingerprint,
      beatGrid: DjBeatGrid(
        bpm: tempo.bpm,
        confidence: tempoConfidence,
        firstBeatMs: beatPositions.isEmpty ? tempo.beatOffsetMs : beatPositions.first,
        beatMs: beatPositions,
        downbeatMs: downbeat.positions,
        downbeatConfidence: downbeat.downbeatConfidence,
        barConfidence: downbeat.barConfidence,
        phraseConfidence: downbeat.phraseConfidence,
        beatsPerBar: 4,
        beatsPerPhrase: 16,
      ),
      keyRoot: key.root,
      keyMode: key.mode,
      keyConfidence: key.confidence,
      harmonicChanges: harmonicChanges,
      sections: sections,
      energyCurve: energy,
      spectrum: spectrum,
      dspAnalysis: dspAnalysis,
      transitions: markers,
      silenceRegions: detectedSilence,
      waveformSegments: waveformSegments,
      analysisConfidence: confidence,
      analysisVersion: analysisVersion,
    );
  }

  /// Builds compact peak envelopes from real PCM16 windows only.
  /// Each window remains a separate segment; unanalysed gaps are never filled.
  List<DjWaveformSegment> _buildWaveformSegments(
    List<DjDecodedPcmWindow> windows,
    int durationMs,
  ) {
    const maxBins = 192;
    final segments = <DjWaveformSegment>[];
    for (final window in windows) {
      if (window.sampleRate < 8000 ||
          window.channels < 1 ||
          window.channels > 8 ||
          window.startMs < 0 ||
          window.startMs >= durationMs) {
        continue;
      }
      final bytesPerFrame = 2 * window.channels;
      final frameCount = window.pcm.length ~/ bytesPerFrame;
      if (frameCount < 2) continue;
      final measuredDurationMs =
          (frameCount * 1000 / window.sampleRate).floor();
      final endMs = math.min(
        durationMs,
        window.startMs + measuredDurationMs,
      ).toInt();
      if (endMs <= window.startMs) continue;

      final binCount = math.min(maxBins, frameCount).toInt();
      final peaks = List<double>.filled(binCount, 0.0);
      final data = ByteData.sublistView(window.pcm);
      for (var frame = 0; frame < frameCount; frame++) {
        final bin = math.min(
          binCount - 1,
          frame * binCount ~/ frameCount,
        ).toInt();
        for (var channel = 0; channel < window.channels; channel++) {
          final sample = data.getInt16(
            frame * bytesPerFrame + channel * 2,
            Endian.little,
          );
          final magnitude = (sample / 32768.0).abs();
          if (magnitude > peaks[bin]) peaks[bin] = magnitude;
        }
      }
      segments.add(DjWaveformSegment(
        startMs: window.startMs,
        endMs: endMs,
        peaks: peaks,
      ));
    }
    segments.sort((a, b) => a.startMs.compareTo(b.startMs));
    return segments;
  }

  /// Measures the DSP-ENGINE offline-analysis inputs from actual signed PCM16.
  /// The bass filter is reset for each sampled window; gaps are never treated as audio.
  DspAnalysisMetrics _measureDspAnalysis(List<DjDecodedPcmWindow> windows) {
    var samplePeak = 0.0;
    var truePeak = 0.0;
    var squareSum = 0.0;
    var bassSquareSum = 0.0;
    var sampleCount = 0;
    var bassCount = 0;
    const floor = 1.0e-8;

    for (final window in windows) {
      if (window.sampleRate < 8000 || window.channels < 1 ||
          window.channels > 8 || window.pcm.length < 2 * window.channels) {
        continue;
      }
      final frameBytes = 2 * window.channels;
      final frameCount = window.pcm.length ~/ frameBytes;
      if (frameCount < 4) continue;
      final data = ByteData.sublistView(window.pcm);
      final mono = List<double>.filled(frameCount, 0);
      for (var frame = 0; frame < frameCount; frame++) {
        var monoSum = 0.0;
        for (var channel = 0; channel < window.channels; channel++) {
          final value = data.getInt16(frame * frameBytes + channel * 2, Endian.little) / 32768.0;
          final magnitude = value.abs();
          if (magnitude > samplePeak) samplePeak = magnitude;
          squareSum += value * value;
          sampleCount++;
          monoSum += value;
        }
        mono[frame] = monoSum / window.channels;
      }

      // Four-times inter-sample peak estimate using Catmull-Rom interpolation.
      // Measure channels independently so anti-phase stereo cannot cancel.
      // This is a practical oversampled estimate, not a certified BS.1770 meter.
      for (var i = 1; i < frameCount - 2; i++) {
        for (var channel = 0; channel < window.channels; channel++) {
          double at(int frame) => data.getInt16(
                frame * frameBytes + channel * 2,
                Endian.little,
              ) / 32768.0;
          final a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2);
          for (var phase = 1; phase < 4; phase++) {
            final t = phase / 4.0;
            final t2 = t * t, t3 = t2 * t;
            final value = 0.5 * (
              2 * b + (-a + c) * t +
              (2 * a - 5 * b + 4 * c - d) * t2 +
              (-a + 3 * b - 3 * c + d) * t3
            );
            if (value.abs() > truePeak) truePeak = value.abs();
          }
        }
      }
      if (samplePeak > truePeak) truePeak = samplePeak;

      final alpha = 1.0 - math.exp(-2.0 * math.pi * 120.0 / window.sampleRate);
      var low = 0.0;
      for (final value in mono) {
        low += alpha * (value - low);
        bassSquareSum += low * low;
        bassCount++;
      }
    }

    if (sampleCount == 0 || bassCount == 0) return const DspAnalysisMetrics();
    final rms = math.sqrt(squareSum / sampleCount);
    final bassRms = math.sqrt(bassSquareSum / bassCount);
    double db(double value) => 20.0 * math.log(math.max(value, floor)) / math.ln10;
    final samplePeakDb = db(samplePeak).clamp(-160.0, 6.0).toDouble();
    final rmsDb = db(rms).clamp(-160.0, 0.1).toDouble();
    return DspAnalysisMetrics(
      samplePeakDb: samplePeakDb,
      truePeakDb: db(truePeak).clamp(-160.0, 6.0).toDouble(),
      rmsDb: rmsDb,
      crestDb: (samplePeakDb - rmsDb).clamp(0.0, 30.0).toDouble(),
      bassEnergyDb: db(bassRms).clamp(-160.0, 0.1).toDouble(),
    );
  }

  /// Measures 100 ms RMS frames directly from decoded signed PCM16.
  /// Frames retain their absolute track timestamps; the detector will split
  /// evidence at gaps between windows rather than bridging missing audio.
  List<DjRmsSample> _extractRmsSamples(
    List<DjDecodedPcmWindow> windows,
    int durationMs,
  ) {
    const frameDurationMs = 100;
    final result = <DjRmsSample>[];
    for (final window in windows) {
      if (window.sampleRate <= 0 || window.channels <= 0 ||
          window.startMs < 0 || window.pcm.length < 2 * window.channels) {
        continue;
      }
      final bytesPerFrame = 2 * window.channels;
      final frameSampleCount = math
          .max(1, window.sampleRate * frameDurationMs ~/ 1000)
          .toInt();
      final data = ByteData.sublistView(window.pcm);
      var byteOffset = 0;
      while (byteOffset + bytesPerFrame <= window.pcm.length) {
        final remaining = window.pcm.length - byteOffset;
        final availableFrames = remaining ~/ bytesPerFrame;
        final frames = math.min(frameSampleCount, availableFrames).toInt();
        final frameStartMs = window.startMs +
            ((byteOffset ~/ bytesPerFrame) * 1000 ~/ window.sampleRate);
        if (frameStartMs >= durationMs) break;
        // Ignore a truncated trailing fragment; it is not a reliable RMS window.
        if (frames < frameSampleCount ~/ 2) break;
        var squareSum = 0.0;
        final sampleCount = frames * window.channels;
        for (var i = 0; i < sampleCount; i++) {
          final sample = data.getInt16(byteOffset + i * 2, Endian.little);
          final normalized = sample / 32768.0;
          squareSum += normalized * normalized;
        }
        final rms = math.sqrt(squareSum / sampleCount);
        final measuredMs =
            math.max(1, frames * 1000 ~/ window.sampleRate).toInt();
        result.add(DjRmsSample(
          timeMs: frameStartMs,
          rms: rms,
          windowMs: measuredMs,
        ));
        byteOffset += frames * bytesPerFrame;
        if (byteOffset >= window.pcm.length) break;
      }
    }
    return result;
  }

  ({double confidence, double phaseStability, bool hasEvidence}) _aggregateBeatEvidence(
    List<_FeatureSample> samples,
  ) {
    final values = samples
        .where((s) => s.features.beatConfidence > 0)
        .map((s) => s.features.beatConfidence)
        .toList();
    if (values.isEmpty) {
      return (confidence: 0.0, phaseStability: 0.0, hasEvidence: false);
    }
    final confidence = values.reduce((a, b) => a + b) / values.length;
    final stabilityValues = samples
        .where((s) => s.features.beatPhaseStability > 0)
        .map((s) => s.features.beatPhaseStability)
        .toList();
    final stability = stabilityValues.isEmpty
        ? 0.0
        : stabilityValues.reduce((a, b) => a + b) / stabilityValues.length;
    return (
      confidence: confidence.clamp(0.0, 0.95).toDouble(),
      phaseStability: stability.clamp(0.0, 1.0).toDouble(),
      hasEvidence: true,
    );
  }

  List<int> _aggregateBeats(
    List<_BpmSample> bpmSamples,
    List<_FeatureSample> featureSamples,
    int durationMs,
  ) {
    // Build local beat observations from decoded feature windows first. The
    // feature detector is intentionally conservative, so a perfectly valid
    // BPM estimate must also be allowed to supply the global grid when the
    // onset detector does not expose enough individual beats.
    final observations = <_BeatObservation>[];

    for (final sample in featureSamples) {
      final confidence = sample.features.beatConfidence;
      final local = sample.features.beatMs;
      if (confidence <= 0 || local.length < 4) continue;

      final diffs = <double>[];
      for (var i = 1; i < local.length; i++) {
        final d = (local[i] - local[i - 1]).toDouble();
        if (d > 200 && d < 1500) diffs.add(d);
      }
      if (diffs.length < 3) continue;

      diffs.sort();
      final period = diffs[diffs.length ~/ 2];
      observations.add(_BeatObservation(
        sample.window.startMs + local.first,
        period,
        confidence,
      ));
    }

    // Fallback: use the independently estimated local BPMs. This is important
    // for codec-agnostic PCM analysis because BPM can be reliable even when
    // the onset/phase detector is too conservative for a particular window.
    //
    // Do NOT use the median BPM here: when a track contains incompatible local
    // tempos (e.g. 120 BPM + 80 BPM), the median creates a fabricated 100 BPM
    // grid. Instead, choose the strongest compatible tempo cluster.
    if (observations.isEmpty) {
      for (final sample in bpmSamples) {
        final bpm = sample.estimate.bpm;
        if (!bpm.isFinite || bpm <= 40 || bpm >= 240) continue;
        final period = 60000.0 / bpm;
        if (period <= 200 || period >= 1500) continue;
        observations.add(_BeatObservation(
          sample.window.startMs + sample.estimate.beatOffsetMs,
          period,
          sample.estimate.confidence.clamp(0.0, 0.95).toDouble(),
        ));
      }
    }

    if (observations.isEmpty) return const [];

    // Pick the local period with the strongest actual support. Only genuinely
    // compatible periods are clustered; half/double tempo is deliberately not
    // treated as compatibility here because doing so can manufacture a mixed
    // beat grid from different sections.
    var best = observations.first;
    var bestSupport = -1.0;
    for (final candidate in observations) {
      var support = 0.0;
      for (final other in observations) {
        final tolerance = math.max(18.0, candidate.periodMs * 0.045);
        if ((candidate.periodMs - other.periodMs).abs() <= tolerance) {
          support += other.confidence;
        }
      }
      if (support > bestSupport ||
          (support == bestSupport && candidate.confidence > best.confidence)) {
        bestSupport = support;
        best = candidate;
      }
    }

    final period = best.periodMs;
    final phaseSamples = observations.where((o) {
      final tolerance = math.max(18.0, period * 0.045);
      return (o.periodMs - period).abs() <= tolerance;
    }).toList();
    if (phaseSamples.isEmpty) return const [];

    // Circular weighted phase average across only the selected tempo cluster.
    var sinSum = 0.0;
    var cosSum = 0.0;
    var weightSum = 0.0;
    for (final sample in phaseSamples) {
      final phase = (sample.firstMs % period) / period * 2 * math.pi;
      final weight = math.max(0.01, sample.confidence);
      sinSum += math.sin(phase) * weight;
      cosSum += math.cos(phase) * weight;
      weightSum += weight;
    }
    if (weightSum <= 0) return const [];

    final phaseAngle = math.atan2(sinSum, cosSum);
    final normalizedPhase =
        phaseAngle < 0 ? phaseAngle + 2 * math.pi : phaseAngle;
    final phaseMs = normalizedPhase / (2 * math.pi) * period;

    var firstBeat = phaseMs.round();
    final periodInt = math.max(1, period.round());
    firstBeat %= periodInt;

    final positions = <int>[];
    var beat = firstBeat;
    while (beat < durationMs) {
      if (beat >= 0) positions.add(beat);
      beat += periodInt;
    }

    // Require enough evidence for a useful track-wide grid. A four-beat grid
    // is the minimum needed by phrase/bar alignment.
    return positions.length >= 4 ? positions : const [];
  }

  double _phaseDistance(int a, int b, double period) {
    if (period <= 0) return 1.0;
    final raw = ((a - b) % period).abs();
    return math.min(raw, period - raw);
  }

  _TempoAggregate _aggregateTempo(List<_BpmSample> samples) {
    if (samples.isEmpty) return const _TempoAggregate();

    final values = samples.map((s) => s.estimate.bpm).toList()..sort();
    final median = values[values.length ~/ 2];
    final deviations = values.map((v) => (v - median).abs()).toList();
    final meanDeviation = deviations.isEmpty
        ? 0.0
        : deviations.reduce((a, b) => a + b) / deviations.length;
    final agreement =
        (1.0 - meanDeviation / 12.0).clamp(0.0, 1.0).toDouble();
    final source = samples.fold<double>(
          0,
          (sum, sample) => sum + sample.estimate.confidence,
        ) /
        samples.length;
    final confidence =
        (source * 0.62 + agreement * 0.38).clamp(0.0, 0.90).toDouble();

    final period = math.max(1, (60000 / median).round());
    final offsets = samples
        .map((s) => ((s.estimate.beatOffsetMs % period) + period) % period)
        .toList()
      ..sort();

    return _TempoAggregate(
      bpm: median,
      confidence: confidence,
      beatOffsetMs: offsets[offsets.length ~/ 2],
    );
  }

  _KeyAggregate _aggregateKey(List<_FeatureSample> samples) {
    final weighted = <String, double>{};
    final roots = <String, int>{};
    final modes = <String, String>{};

    for (final sample in samples) {
      final f = sample.features;
      if (f.keyRoot == null ||
          f.keyRoot! < 0 ||
          f.keyRoot! > 11 ||
          (f.keyMode != 'major' && f.keyMode != 'minor') ||
          !f.keyConfidence.isFinite ||
          f.keyConfidence <= 0 ||
          f.keyConfidence > 1.0) {
        continue;
      }
      final k = '\${f.keyRoot}:\${f.keyMode}';
      weighted[k] = (weighted[k] ?? 0) + f.keyConfidence;
      roots[k] = f.keyRoot!;
      modes[k] = f.keyMode!;
    }

    if (weighted.isEmpty) return const _KeyAggregate();
    final ranked = weighted.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.first;
    final total = weighted.values.fold<double>(0, (a, b) => a + b);
    final dominance = total <= 0 ? 0.0 : best.value / total;
    final confidence = (best.value / math.max(1, samples.length) * 0.65 +
            dominance * 0.35)
        .clamp(0.0, 0.95)
        .toDouble();

    return _KeyAggregate(
      root: roots[best.key],
      mode: modes[best.key],
      confidence: confidence,
    );
  }

  List<DjEnergyPoint> _buildEnergyCurve(
    int durationMs,
    List<_BpmSample> bpmSamples,
    List<_FeatureSample> featureSamples,
  ) {
    final points = <DjEnergyPoint>[];

    for (final sample in featureSamples) {
      final f = sample.features;
      final raw = f.bodyEnergy ?? f.headEnergy ?? f.peakEnergy;
      if (raw == null || !raw.isFinite) continue;
      final value = _normalizeEnergy(raw);
      final loudness = _normalizeEnergy(f.bodyEnergy ?? raw);
      points.add(DjEnergyPoint(
        timeMs: sample.window.startMs.clamp(0, durationMs),
        value: value,
        loudness: loudness,
        bass: (value * 0.80).clamp(0.0, 1.0).toDouble(),
        mids: f.midsEnergy.clamp(0.0, 1.0).toDouble(),
        highs: f.highsEnergy.clamp(0.0, 1.0).toDouble(),
        slope: 0.0,
      ));
    }

    for (final sample in bpmSamples) {
      if (points.any((p) => p.timeMs == sample.window.startMs)) continue;
      final value = (sample.estimate.energy ?? 0.5).clamp(0.0, 1.0).toDouble();
      points.add(DjEnergyPoint(
        timeMs: sample.window.startMs.clamp(0, durationMs),
        value: value,
        loudness: (sample.estimate.loudness ?? value).clamp(0.0, 1.0).toDouble(),
        slope: 0.0,
      ));
    }

    points.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return points;
  }

  ({List<int> positions, double downbeatConfidence, double barConfidence, double phraseConfidence})
      _aggregateDownbeatEvidence(List<_FeatureSample> samples) {
    final positions = <int>[];
    final downbeatValues = <double>[];
    final barValues = <double>[];
    final phraseValues = <double>[];

    for (final sample in samples) {
      final features = sample.features;
      // Only accept explicitly measured accent positions. Beat periodicity,
      // key confidence, or section confidence are not substitutes for meter.
      if (features.downbeatMs.isEmpty ||
          !features.downbeatConfidence.isFinite ||
          features.downbeatConfidence < 0.35 ||
          !features.barConfidence.isFinite ||
          features.barConfidence < 0.35) {
        continue;
      }
      for (final localMs in features.downbeatMs) {
        if (localMs < 0) continue;
        final globalMs = sample.window.startMs + localMs;
        if (globalMs >= 0) positions.add(globalMs);
      }
      downbeatValues.add(features.downbeatConfidence.clamp(0.0, 0.85).toDouble());
      barValues.add(features.barConfidence.clamp(0.0, 0.85).toDouble());
      if (features.phraseConfidence.isFinite &&
          features.phraseConfidence >= 0.35) {
        phraseValues.add(features.phraseConfidence.clamp(0.0, 0.75).toDouble());
      }
    }

    positions.sort();
    final uniquePositions = <int>[];
    for (final position in positions) {
      if (uniquePositions.isEmpty ||
          position - uniquePositions.last > 80) {
        uniquePositions.add(position);
      }
    }
    if (uniquePositions.length < 3 || downbeatValues.isEmpty) {
      return (
        positions: const <int>[],
        downbeatConfidence: 0.0,
        barConfidence: 0.0,
        phraseConfidence: 0.0,
      );
    }

    double mean(List<double> values) =>
        values.reduce((a, b) => a + b) / values.length;
    return (
      positions: uniquePositions,
      downbeatConfidence: mean(downbeatValues),
      barConfidence: mean(barValues),
      phraseConfidence: phraseValues.isEmpty ? 0.0 : mean(phraseValues),
    );
  }

  List<DjTimePoint> _detectHarmonicChanges(List<_FeatureSample> samples) {
    final ordered = samples.where((s) {
      final f = s.features;
      return f.keyRoot != null &&
          f.keyRoot! >= 0 &&
          f.keyRoot! <= 11 &&
          (f.keyMode == 'major' || f.keyMode == 'minor') &&
          f.keyConfidence.isFinite &&
          f.keyConfidence >= 0.35 &&
          f.keyConfidence <= 1.0;
    }).toList()..sort((a, b) => a.window.startMs.compareTo(b.window.startMs));
    if (ordered.length < 2) return const [];
    final changes = <DjTimePoint>[];
    for (var i = 1; i < ordered.length; i++) {
      final a = ordered[i - 1].features, b = ordered[i].features;
      if (a.keyRoot == b.keyRoot && a.keyMode == b.keyMode) continue;
      final confidence = math.min(a.keyConfidence, b.keyConfidence).clamp(0.0, 0.9).toDouble();
      if (confidence >= 0.38) changes.add(DjTimePoint(ordered[i].window.startMs, confidence: confidence));
    }
    return changes;
  }

  DjSpectralProfile _aggregateSpectrum(List<_FeatureSample> samples) {
    if (samples.isEmpty) return const DjSpectralProfile();
    var bass = 0.0, mids = 0.0, highs = 0.0, centroid = 0.0;
    var flux = 0.0, density = 0.0, count = 0;
    for (final sample in samples) {
      final f = sample.features;
      if (f.bassEnergy <= 0 && f.midsEnergy <= 0 && f.highsEnergy <= 0) continue;
      bass += f.bassEnergy;
      mids += f.midsEnergy;
      highs += f.highsEnergy;
      centroid += f.spectralCentroid;
      flux += f.spectralFlux;
      density += f.bassDensity;
      count++;
    }
    if (count == 0) return const DjSpectralProfile();
    return DjSpectralProfile(
      bass: (bass / count).clamp(0.0, 1.0).toDouble(),
      mids: (mids / count).clamp(0.0, 1.0).toDouble(),
      highs: (highs / count).clamp(0.0, 1.0).toDouble(),
      centroid: (centroid / count).clamp(0.0, 1.0).toDouble(),
      bassDensity: (density / count).clamp(0.0, 1.0).toDouble(),
      spectralFlux: (flux / count).clamp(0.0, 1.0).toDouble(),
      confidence: count >= 3 ? 0.78 : 0.58,
    );
  }

  List<DjSection> _buildSections(
    int durationMs,
    List<_FeatureSample> samples,
  ) {
    final raw = <DjSection>[];
    for (final sample in samples) {
      final type = _mapSection(sample.features.sectionHint);
      if (type == DjSectionType.unknown) continue;
      final start = sample.window.startMs.clamp(0, durationMs);
      final frames = sample.window.pcm.length ~/
          math.max(1, 2 * sample.window.channels);
      final length = math.max(
        1000,
        math.min(durationMs - start, frames * 1000 ~/ sample.window.sampleRate),
      );
      final end = (start + length).clamp(start, durationMs);
      raw.add(DjSection(
        type: type,
        startMs: start,
        endMs: end,
        // Key confidence describes harmonic evidence, not section
        // classification. Until section-specific confidence is measured,
        // keep structural labels deliberately conservative.
        confidence: 0.55,
        energy: _featureEnergy(sample.features),
      ));
    }

    raw.sort((a, b) => a.startMs.compareTo(b.startMs));
    if (raw.isEmpty) return const [];

    // Windows overlap. Merge compatible evidence instead of exposing a list of
    // overlapping 12–15 s "sections" to the transition brain.
    final merged = <DjSection>[];
    for (final section in raw) {
      if (merged.isEmpty) {
        merged.add(section);
        continue;
      }
      final previous = merged.last;
      final sameType = previous.type == section.type;
      final touches = section.startMs <= previous.endMs + 2500;
      if (sameType && touches) {
        final weightA = math.max(0.05, previous.confidence);
        final weightB = math.max(0.05, section.confidence);
        final confidence = ((previous.confidence * weightA +
                    section.confidence * weightB) /
                (weightA + weightB))
            .clamp(0.0, 0.95)
            .toDouble();
        final energy = ((previous.energy * weightA + section.energy * weightB) /
                (weightA + weightB))
            .clamp(0.0, 1.0)
            .toDouble();
        merged[merged.length - 1] = DjSection(
          type: previous.type,
          startMs: math.min(previous.startMs, section.startMs),
          endMs: math.max(previous.endMs, section.endMs),
          confidence: confidence,
          energy: energy,
        );
      } else {
        merged.add(section);
      }
    }
    return merged;
  }

  DjTransitionMarkers _buildMarkers(
    int durationMs,
    List<_FeatureSample> samples,
    List<DjSection> sections,
    List<int> beatPositions,
  ) {
    int? intro;
    int? outroStart;
    final safeIns = <DjTimePoint>[];
    final safeOuts = <DjTimePoint>[];
    final risky = <DjTimePoint>[];

    for (final sample in samples) {
      final f = sample.features;
      final base = sample.window.startMs.clamp(0, durationMs);

      if (sample.window.role == 'start') {
        if (f.introHintMs != null) {
          final point = _snapToBeat((base + f.introHintMs!).clamp(0, durationMs), beatPositions, toleranceMs: 500);
          intro = intro == null ? point : math.min(intro, point);
          safeIns.add(DjTimePoint(point, confidence: 0.72));
        }
      }

      if (sample.window.role == 'end' && f.outroHintMs != null) {
        outroStart = _snapToBeat((durationMs - f.outroHintMs!).clamp(0, durationMs), beatPositions, toleranceMs: 500);
        safeOuts.add(DjTimePoint(outroStart, confidence: 0.78));
      }

      // A detected local drop/peak is a musical boundary, but it is usually a
      // risky place to inject another full-energy track.
      if (f.dropHintMs != null) {
        final point = _snapToBeat((base + f.dropHintMs!).clamp(0, durationMs), beatPositions, toleranceMs: 350);
        risky.add(DjTimePoint(point, confidence: 0.68));
      }
    }

    // Structural boundaries are useful candidate anchors. Breakdown/build
    // entries are generally safer mix-ins than drops/choruses.
    for (final section in sections) {
      final point = DjTimePoint(
        section.startMs,
        confidence: section.confidence.clamp(0.0, 0.95).toDouble(),
      );
      switch (section.type) {
        case DjSectionType.intro:
        case DjSectionType.build:
        case DjSectionType.breakdown:
          safeIns.add(point);
          break;
        case DjSectionType.outro:
          safeOuts.add(point);
          break;
        case DjSectionType.drop:
        case DjSectionType.chorus:
          risky.add(point);
          break;
        default:
          break;
      }
    }

    safeIns.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    safeOuts.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    risky.sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return DjTransitionMarkers(
      bestIntroMs: intro,
      bestOutroMs: outroStart,
      safeMixIns: safeIns,
      safeMixOuts: safeOuts,
      riskyPoints: risky,
    );
  }

  int _snapToBeat(int target, List<int> beats, {required int toleranceMs}) {
    if (beats.isEmpty) return target;
    var best = target;
    var bestDistance = toleranceMs + 1;
    for (final beat in beats) {
      final distance = (beat - target).abs();
      if (distance < bestDistance) { bestDistance = distance; best = beat; }
      if (beat > target + toleranceMs) break;
    }
    return bestDistance <= toleranceMs ? best : target;
  }

  double _featureEnergy(DjPcmFeatures f) {
    return _normalizeEnergy(f.bodyEnergy ?? f.headEnergy ?? f.peakEnergy ?? 0.5);
  }

  double _normalizeEnergy(double value) {
    if (!value.isFinite || value <= 0) return 0.0;
    return (math.log(1 + value) / math.log(1 + 12000))
        .clamp(0.0, 1.0)
        .toDouble();
  }

  double _flux(List<DjEnergyPoint> points) {
    if (points.length < 2) return 0.5;
    var sum = 0.0;
    for (var i = 1; i < points.length; i++) {
      sum += (points[i].value - points[i - 1].value).abs();
    }
    return (sum / (points.length - 1)).clamp(0.0, 1.0).toDouble();
  }

  double _overallConfidence(
    double tempo,
    double key,
    double energy,
    double structure,
  ) {
    final values = <double>[
      if (tempo > 0) tempo,
      if (key > 0) key,
      if (energy > 0) energy,
      if (structure > 0) structure,
    ];
    if (values.isEmpty) return 0;
    return (values.reduce((a, b) => a + b) / values.length)
        .clamp(0.0, 0.95)
        .toDouble();
  }

  DjSectionType _mapSection(String hint) {
    return switch (hint) {
      'intro' || 'quiet_intro' => DjSectionType.intro,
      'build' => DjSectionType.build,
      'drop' => DjSectionType.drop,
      'chorus' => DjSectionType.chorus,
      'breakdown' => DjSectionType.breakdown,
      'outro' || 'quiet_outro' => DjSectionType.outro,
      'energetic' => DjSectionType.instrumental,
      _ => DjSectionType.unknown,
    };
  }
}

class _BpmSample {
  final DjDecodedPcmWindow window;
  final DjPcmBpmEstimate estimate;
  const _BpmSample(this.window, this.estimate);
}

class _FeatureSample {
  final DjDecodedPcmWindow window;
  final DjPcmFeatures features;
  const _FeatureSample(this.window, this.features);
}

class _TempoAggregate {
  final double? bpm;
  final double confidence;
  final int beatOffsetMs;
  const _TempoAggregate({
    this.bpm,
    this.confidence = 0,
    this.beatOffsetMs = 0,
  });
}

class _KeyAggregate {
  final int? root;
  final String? mode;
  final double confidence;
  const _KeyAggregate({
    this.root,
    this.mode,
    this.confidence = 0,
  });
}

class _BeatObservation {
  final int firstMs;
  final double periodMs;
  final double confidence;
  const _BeatObservation(this.firstMs, this.periodMs, this.confidence);
}
