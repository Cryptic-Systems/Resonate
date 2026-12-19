import '../core/dj_types.dart';

bool beatGridHasInvalidTiming(List<int> beats, List<int> downbeats) {
  if (beats.any((time) => time < 0) ||
      downbeats.any((time) => time < 0)) {
    return true;
  }
  for (var i = 1; i < beats.length; i++) {
    if (beats[i] <= beats[i - 1]) return true;
  }
  for (var i = 1; i < downbeats.length; i++) {
    if (downbeats[i] <= downbeats[i - 1]) return true;
  }
  final beatSet = beats.toSet();
  return downbeats.any((time) => !beatSet.contains(time));
}

/// A confidence-gated, player-agnostic automatic loop proposal.
///
/// This class only chooses a musical window. It never starts a loop; the
/// Media3 owner must validate deck/track identity and own activation/cleanup.
class DjAutomaticLoopPlan {
  const DjAutomaticLoopPlan({
    required this.startMs,
    required this.endMs,
    required this.triggerAtMs,
    required this.bars,
    required this.sectionType,
    required this.confidence,
    required this.reason,
  });

  final int startMs;
  final int endMs;
  final int triggerAtMs;
  final int bars;
  final DjSectionType sectionType;
  final double confidence;
  final String reason;

  int get durationMs => endMs - startMs;
}

class DjAutomaticLoopPlanner {
  static const int defaultMaxLoopDurationMs = 1 << 30;
  static const int minimumLoopDurationMs = 500;

  const DjAutomaticLoopPlanner();

  DjAutomaticLoopPlan? plan({
    required DjTrackProfile profile,
    required int currentPositionMs,
    required DjTransitionKind transitionKind,
    int maxLoopDurationMs = defaultMaxLoopDurationMs,
    double minimumConfidence = 0.70,
  }) {
    if (currentPositionMs < 0 ||
        maxLoopDurationMs < minimumLoopDurationMs ||
        !minimumConfidence.isFinite ||
        minimumConfidence < 0.0 ||
        minimumConfidence > 1.0 ||
        !profile.analysisConfidence.isFinite ||
        profile.analysisConfidence < minimumConfidence) {
      return null;
    }

    final grid = profile.beatGrid;
    final bpm = grid.bpm;
    if (!grid.usable ||
        bpm == null ||
        !bpm.isFinite ||
        !grid.confidence.isFinite ||
        grid.confidence < minimumConfidence ||
        !grid.barConfidence.isFinite ||
        grid.barConfidence < minimumConfidence ||
        !grid.downbeatConfidence.isFinite ||
        grid.downbeatConfidence < minimumConfidence ||
        grid.beatsPerBar < 2 ||
        grid.beatsPerBar > 12 ||
        grid.beatMs.length < grid.beatsPerBar * 2 ||
        grid.downbeatMs.isEmpty ||
        beatGridHasInvalidTiming(grid.beatMs, grid.downbeatMs)) {
      return null;
    }

    final Set<DjSectionType> allowedSections;
    switch (transitionKind) {
      case DjTransitionKind.breakdownDrop:
        allowedSections = const {
          DjSectionType.breakdown,
          DjSectionType.build,
        };
        break;
      case DjTransitionKind.phraseBlend:
        allowedSections = const {
          DjSectionType.breakdown,
          DjSectionType.bridge,
          DjSectionType.instrumental,
        };
        break;
      default:
        return null;
    }

    final beatMs = grid.beatMs;
    final downbeats = grid.downbeatMs.toSet();
    final sections = profile.sections
        .where((section) =>
            allowedSections.contains(section.type) &&
            section.confidence.isFinite &&
            section.confidence >= minimumConfidence &&
            section.startMs >= 0 &&
            section.endMs > section.startMs &&
            section.endMs > currentPositionMs &&
            (profile.durationMs == null ||
                (profile.durationMs! > 0 && section.endMs <= profile.durationMs!)))
        .toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));

    for (final section in sections) {
      for (var beatIndex = 0; beatIndex < beatMs.length; beatIndex++) {
        final startMs = beatMs[beatIndex];
        if (startMs < currentPositionMs ||
            startMs < section.startMs ||
            startMs >= section.endMs ||
            !downbeats.contains(startMs)) {
          continue;
        }

        // Prefer two bars when they fit; otherwise use one complete bar.
        for (final bars in const [2, 1]) {
          final endBeatIndex = beatIndex + grid.beatsPerBar * bars;
          if (endBeatIndex >= beatMs.length) continue;
          final endMs = beatMs[endBeatIndex];
          final durationMs = endMs - startMs;
          if (durationMs < minimumLoopDurationMs ||
              durationMs > maxLoopDurationMs ||
              endMs > section.endMs) {
            continue;
          }

          final confidence = (profile.analysisConfidence *
                  grid.confidence *
                  grid.barConfidence *
                  grid.downbeatConfidence *
                  section.confidence)
              .clamp(0.0, 1.0)
              .toDouble();
          if (confidence < minimumConfidence) continue;

          return DjAutomaticLoopPlan(
            startMs: startMs,
            endMs: endMs,
            triggerAtMs: startMs,
            bars: bars,
            sectionType: section.type,
            confidence: confidence,
            reason: 'confident_${section.type.name}_bar_loop',
          );
        }
      }
    }
    return null;
  }
}
