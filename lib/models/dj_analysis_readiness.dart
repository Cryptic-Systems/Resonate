import '../dj_engine/core/dj_types.dart';
import 'dj_analysis.dart';

/// Feature-level view of cached DJ analysis. Compact waveform segments
/// describe only the intervals actually decoded, not a full-track cache.
class DjAnalysisReadiness {
  const DjAnalysisReadiness({
    required this.analysisCurrent,
    required this.hasUsableTags,
    required this.hasBeatGrid,
    required this.hasEnergyProfile,
    required this.hasSectionProfile,
    required this.hasWaveformEvidence,
    required this.waveformSampleCoverage,
    required this.hasPsychicReport,
    required this.hasUsablePsychicAnalysis,
  });

  final bool analysisCurrent;
  final bool hasUsableTags;
  final bool hasBeatGrid;
  final bool hasEnergyProfile;
  final bool hasSectionProfile;
  final bool hasWaveformEvidence;
  /// Fraction of track duration represented by valid waveform segments.
  final double waveformSampleCoverage;
  final bool hasPsychicReport;
  final bool hasUsablePsychicAnalysis;

  /// Minimum successful profile contract used by the idle scanner.
  bool get minimumProfileReady =>
      analysisCurrent && hasUsableTags && hasSectionProfile &&
      hasWaveformEvidence && hasPsychicReport;

  /// Coverage across six independently reported analysis capabilities.
  double get featureCoverage {
    // Waveform segments are sparse PCM windows by design. Give them partial
    // credit proportional to measured track-duration coverage instead of
    // treating one small sample as a fully covered feature.
    final ready = [
      hasUsableTags,
      hasBeatGrid,
      hasEnergyProfile,
      hasSectionProfile,
      hasUsablePsychicAnalysis,
    ].where((value) => value).length;
    final waveformContribution =
        waveformSampleCoverage.clamp(0.0, 1.0).toDouble();
    return (ready + waveformContribution) / 6.0;
  }

  factory DjAnalysisReadiness.evaluate({
    required DjAnalysis? analysis,
    required DjTrackProfile? profile,
    required bool hasPsychicReport,
    required bool hasUsablePsychicAnalysis,
  }) {
    final durationMs = profile?.durationMs ?? analysis?.durationMs ?? 0;
    final coverage = _waveformCoverage(
      profile?.waveformSegments ?? const [], durationMs);
    final sections = (profile?.sections.any((section) =>
          section.startMs >= 0 && section.endMs > section.startMs &&
          (durationMs <= 0 || section.startMs < durationMs)) ?? false) ||
        (analysis?.sectionHint != null && analysis!.sectionHint != 'unknown');

    return DjAnalysisReadiness(
      analysisCurrent: analysis != null && !analysis.isStale,
      hasUsableTags: analysis != null &&
          (analysis.hasUsableBpm || analysis.hasUsableKey),
      hasBeatGrid: profile?.beatGrid.usable ?? false,
      hasEnergyProfile: (analysis?.hasUsableEnergy ?? false) ||
          (profile?.energyCurve.any((point) =>
            point.timeMs >= 0 && point.value.isFinite &&
            point.value >= 0 && point.value <= 1) ?? false),
      hasSectionProfile: sections,
      hasWaveformEvidence: coverage > 0,
      waveformSampleCoverage: coverage,
      hasPsychicReport: hasPsychicReport,
      hasUsablePsychicAnalysis: hasUsablePsychicAnalysis,
    );
  }

  static double _waveformCoverage(List<DjWaveformSegment> segments, int durationMs) {
    if (durationMs <= 0 || segments.isEmpty) return 0;
    final intervals = <({int start, int end})>[];
    for (final segment in segments) {
      if (segment.startMs < 0 || segment.startMs >= durationMs ||
          segment.endMs <= segment.startMs || segment.peaks.isEmpty ||
          segment.peaks.any((peak) =>
            !peak.isFinite || peak < 0 || peak > 1)) continue;
      final end = segment.endMs.clamp(0, durationMs).toInt();
      if (end > segment.startMs) {
        intervals.add((start: segment.startMs, end: end));
      }
    }
    if (intervals.isEmpty) return 0;
    intervals.sort((a, b) => a.start.compareTo(b.start));
    var covered = 0, start = intervals.first.start, end = intervals.first.end;
    for (final interval in intervals.skip(1)) {
      if (interval.start <= end) {
        if (interval.end > end) end = interval.end;
      } else {
        covered += end - start;
        start = interval.start;
        end = interval.end;
      }
    }
    covered += end - start;
    return (covered / durationMs).clamp(0.0, 1.0).toDouble();
  }
}
