/// Core, player-agnostic data types for Resonate's next-generation DJ brain.
///
/// This layer intentionally contains no Flutter, audio-player, or codec code.
/// Analysis may be incomplete: every field is nullable/optional where useful so
/// the engine can degrade to ordinary playback instead of blocking a track.

enum DjSectionType { unknown, intro, verse, preChorus, chorus, drop, breakdown, bridge, build, outro, instrumental }

enum DjTransitionKind { outroIntro, phraseBlend, breakdownDrop, beatBlend, energyBridge, safeCrossfade }

enum DjRiskType { bassCollision, energyShock, harmonicConflict, structureCollision, tempoInstability, lowConfidence, silenceEvidenceMismatch, riskyEntry }

class DjTimePoint {
  final int timeMs;
  final double confidence;
  const DjTimePoint(this.timeMs, {this.confidence = 1.0});
}

class DjBeatGrid {
  final double? bpm;
  final double confidence;
  final int? firstBeatMs;
  final List<int> beatMs;
  final List<int> downbeatMs;
  final double downbeatConfidence;
  final double barConfidence;
  final double phraseConfidence;
  final int beatsPerBar;
  final int beatsPerPhrase;

  const DjBeatGrid({
    this.bpm,
    this.confidence = 0,
    this.firstBeatMs,
    this.beatMs = const [],
    this.downbeatMs = const [],
    this.downbeatConfidence = 0,
    this.barConfidence = 0,
    this.phraseConfidence = 0,
    this.beatsPerBar = 4,
    this.beatsPerPhrase = 16,
  });

  bool get usable => bpm != null && bpm! > 40 && bpm! < 240 && confidence >= 0.35;
}

class DjSection {
  final DjSectionType type;
  final int startMs;
  final int endMs;
  final double confidence;
  final double energy;

  const DjSection({
    required this.type,
    required this.startMs,
    required this.endMs,
    this.confidence = 0,
    this.energy = 0.5,
  });

  int get durationMs => (endMs - startMs).clamp(0, 1 << 30);
}

class DjEnergyPoint {
  final int timeMs;
  final double value;
  final double loudness;
  final double bass;
  final double mids;
  final double highs;
  final double slope;

  const DjEnergyPoint({
    required this.timeMs,
    required this.value,
    this.loudness = 0.5,
    this.bass = 0.5,
    this.mids = 0.5,
    this.highs = 0.5,
    this.slope = 0.0,
  });
}

class DjSpectralProfile {
  final double bass;
  final double mids;
  final double highs;
  final double centroid;
  final double bassDensity;
  final double spectralFlux;
  final double confidence;

  const DjSpectralProfile({
    this.bass = 0.5,
    this.mids = 0.5,
    this.highs = 0.5,
    this.centroid = 0.5,
    this.bassDensity = 0.5,
    this.spectralFlux = 0.5,
    this.confidence = 0,
  });
}

class DjTransitionMarkers {
  final int? bestIntroMs;
  final int? bestOutroMs;
  final List<DjTimePoint> safeMixIns;
  final List<DjTimePoint> safeMixOuts;
  final List<DjTimePoint> riskyPoints;

  const DjTransitionMarkers({
    this.bestIntroMs,
    this.bestOutroMs,
    this.safeMixIns = const [],
    this.safeMixOuts = const [],
    this.riskyPoints = const [],
  });
}

/// Confidence-weighted near-silence evidence measured from decoded PCM.
/// This is descriptive track metadata only; it never executes playback actions.
class DjSilenceRegion {
  final int startMs;
  final int endMs;
  final double minimumDbfs;
  final double confidence;

  const DjSilenceRegion({
    required this.startMs,
    required this.endMs,
    required this.minimumDbfs,
    required this.confidence,
  });

  int get durationMs => (endMs - startMs).clamp(0, 1 << 30);
}

/// Richer replacement/future companion to the current DjAnalysis model.
/// Measured from decoded PCM16, never inferred from DJ energy scores.
/// All level values are dBFS; true peak may exceed 0 dBFS due to inter-sample peaks.
class DspAnalysisMetrics {
  final double samplePeakDb;
  final double truePeakDb;
  final double rmsDb;
  final double crestDb;
  final double bassEnergyDb;
  /// Measured DSP-ENGINE offline safe-bass cap; null means not probed.
  final double? maxSafeBassDb;

  const DspAnalysisMetrics({
    this.samplePeakDb = -160,
    this.truePeakDb = -160,
    this.rmsDb = -160,
    this.crestDb = 0,
    this.bassEnergyDb = -160,
    this.maxSafeBassDb,
  });

  bool get isMeasured => samplePeakDb > -160 || truePeakDb > -160 || rmsDb > -160;
  bool get isValid => [
    samplePeakDb, truePeakDb, rmsDb, crestDb, bassEnergyDb,
  ].every((v) => v.isFinite) &&
      samplePeakDb >= -160 && samplePeakDb <= 6 &&
      truePeakDb >= -160 && truePeakDb <= 6 &&
      rmsDb >= -160 && rmsDb <= 0.1 &&
      crestDb >= 0 && crestDb <= 30 &&
      bassEnergyDb >= -160 && bassEnergyDb <= 0.1 &&
      (maxSafeBassDb == null ||
          (maxSafeBassDb!.isFinite && maxSafeBassDb! >= 0 && maxSafeBassDb! <= 18));
}

/// A measured peak-envelope slice from one decoded PCM window.
/// The interval is track-relative and does not imply coverage outside it.
class DjWaveformSegment {
  final int startMs;
  final int endMs;
  /// Normalized absolute peak per time bin, in the inclusive range [0, 1].
  final List<double> peaks;

  const DjWaveformSegment({
    required this.startMs,
    required this.endMs,
    required this.peaks,
  });

  int get durationMs => (endMs - startMs).clamp(0, 1 << 30);
}

class DjTrackProfile {
  final String songId;
  final int? durationMs;
  final String? fingerprint;
  final DjBeatGrid beatGrid;
  final int? keyRoot;
  final String? keyMode;
  final double keyConfidence;
  final List<DjTimePoint> harmonicChanges;
  final List<DjSection> sections;
  final List<DjEnergyPoint> energyCurve;
  final DjSpectralProfile spectrum;
  final DspAnalysisMetrics dspAnalysis;
  final DjTransitionMarkers transitions;
  final List<DjSilenceRegion> silenceRegions;
  final List<DjWaveformSegment> waveformSegments;
  final double analysisConfidence;
  final int analysisVersion;
  final Map<String, dynamic>? psychicAnalysis;

  const DjTrackProfile({
    required this.songId,
    this.durationMs,
    this.fingerprint,
    this.beatGrid = const DjBeatGrid(),
    this.keyRoot,
    this.keyMode,
    this.keyConfidence = 0,
    this.harmonicChanges = const [],
    this.sections = const [],
    this.energyCurve = const [],
    this.spectrum = const DjSpectralProfile(),
    this.dspAnalysis = const DspAnalysisMetrics(),
    this.transitions = const DjTransitionMarkers(),
    this.silenceRegions = const [],
    this.waveformSegments = const [],
    this.analysisConfidence = 0,
    this.analysisVersion = 1,
    this.psychicAnalysis,
  });

  DjTrackProfile copyWith({
    Map<String, dynamic>? psychicAnalysis,
    bool clearPsychicAnalysis = false,
  }) =>
      DjTrackProfile(
        songId: songId,
        durationMs: durationMs,
        fingerprint: fingerprint,
        beatGrid: beatGrid,
        keyRoot: keyRoot,
        keyMode: keyMode,
        keyConfidence: keyConfidence,
        harmonicChanges: harmonicChanges,
        sections: sections,
        energyCurve: energyCurve,
        spectrum: spectrum,
        dspAnalysis: dspAnalysis,
        transitions: transitions,
        silenceRegions: silenceRegions,
        waveformSegments: waveformSegments,
        analysisConfidence: analysisConfidence,
        analysisVersion: analysisVersion,
        psychicAnalysis: clearPsychicAnalysis
            ? null
            : psychicAnalysis ?? this.psychicAnalysis,
      );

  bool get hasKey =>
      keyRoot != null && keyRoot! >= 0 && keyRoot! <= 11 &&
      (keyMode == 'major' || keyMode == 'minor') &&
      keyConfidence.isFinite &&
      keyConfidence >= 0.35 &&
      keyConfidence <= 1.0;
  bool get hasTempo => beatGrid.usable;

  DjSection? sectionAt(int positionMs) {
    for (final section in sections) {
      if (positionMs >= section.startMs && positionMs < section.endMs) return section;
    }
    return null;
  }

  /// Energy samples come from short, separated PCM windows. A distant
  /// sample must not be treated as if it described an unanalysed transition.
  static const int maximumEnergyEvidenceDistanceMs = 30000;

  double energyAt(int positionMs) {
    DjEnergyPoint? nearest;
    var distance = maximumEnergyEvidenceDistanceMs + 1;
    for (final point in energyCurve) {
      if (point.timeMs < 0 || !point.value.isFinite ||
          point.value < 0 || point.value > 1) continue;
      final candidateDistance = (point.timeMs - positionMs).abs();
      if (candidateDistance < distance) {
        distance = candidateDistance;
        nearest = point;
      }
    }
    return nearest?.value ?? 0.5;
  }
}

class DjTransitionCandidate {
  final DjTransitionKind kind;
  final int outgoingStartMs;
  final int incomingStartMs;
  final int durationMs;
  final double score;
  final double confidence;
  final Map<String, double> scores;
  final List<DjRiskType> risks;

  const DjTransitionCandidate({
    required this.kind,
    required this.outgoingStartMs,
    required this.incomingStartMs,
    required this.durationMs,
    required this.score,
    required this.confidence,
    this.scores = const {},
    this.risks = const [],
  });

  bool get usable => confidence >= 0.35 && score >= 0.35;
}

class DjExecutionStep {
  final String action;
  final int atMs;
  final Map<String, dynamic> parameters;

  const DjExecutionStep({
    required this.action,
    required this.atMs,
    this.parameters = const {},
  });
}

class DjExecutionPlan {
  final DjTransitionCandidate candidate;
  final List<DjExecutionStep> steps;
  final bool fallback;
  final String reason;

  const DjExecutionPlan({
    required this.candidate,
    this.steps = const [],
    this.fallback = false,
    this.reason = '',
  });
}
