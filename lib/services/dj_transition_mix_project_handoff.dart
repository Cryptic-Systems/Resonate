import '../dj_engine/core/dj_types.dart';
import '../models/mix_project.dart';
import '../models/song.dart';

/// Creates a canonical two-occurrence mix project from an approved
/// Transition Studio candidate. Source cue offsets are preserved both on the
/// track windows and in transition overrides so later timeline work does not
/// confuse source positions with mix-timeline positions.
abstract final class DjTransitionMixProjectHandoff {
  static MixProject create({
    required Song outgoing,
    required Song incoming,
    required DjTransitionCandidate candidate,
    required String projectId,
    required String outgoingOccurrenceId,
    required String incomingOccurrenceId,
    required String transitionId,
    DateTime? now,
  }) {
    final outgoingDuration = outgoing.duration.inMilliseconds;
    final incomingDuration = incoming.duration.inMilliseconds;
    if (outgoingDuration <= 0 || incomingDuration <= 0) {
      throw const FormatException('Both tracks must have a known, positive duration.');
    }
    if (projectId.trim().isEmpty ||
        outgoingOccurrenceId.trim().isEmpty ||
        incomingOccurrenceId.trim().isEmpty ||
        transitionId.trim().isEmpty ||
        outgoingOccurrenceId == incomingOccurrenceId ||
        transitionId == outgoingOccurrenceId ||
        transitionId == incomingOccurrenceId) {
      throw const FormatException('Project, occurrence, and transition IDs must be unique and non-empty.');
    }
    if (candidate.durationMs <= 0 || candidate.durationMs > 120000 ||
        candidate.outgoingStartMs < 0 || candidate.incomingStartMs < 0 ||
        candidate.outgoingStartMs + candidate.durationMs > outgoingDuration ||
        candidate.incomingStartMs + candidate.durationMs > incomingDuration) {
      throw const FormatException('The approved transition cues and duration do not fit both source tracks.');
    }
    if (!candidate.score.isFinite || !candidate.confidence.isFinite) {
      throw const FormatException('The approved candidate contains invalid analysis values.');
    }

    final createdAt = (now ?? DateTime.now()).toUtc();
    final projectName = '${outgoing.title} → ${incoming.title}'.trim();
    final strategySpecificPreview = candidate.kind == DjTransitionKind.breakdownDrop;
    return MixProject(
      id: projectId,
      name: projectName.length > 160 ? projectName.substring(0, 160) : projectName,
      createdAt: createdAt,
      modifiedAt: createdAt,
      creationMode: MixCreationMode.manual,
      tracks: [
        MixProjectTrack(
          id: outgoingOccurrenceId,
          songId: outgoing.id,
          title: outgoing.title,
          artist: outgoing.artist,
          album: outgoing.album,
          durationMs: outgoingDuration,
          cueOutMs: candidate.outgoingStartMs + candidate.durationMs,
        ),
        MixProjectTrack(
          id: incomingOccurrenceId,
          songId: incoming.id,
          title: incoming.title,
          artist: incoming.artist,
          album: incoming.album,
          durationMs: incomingDuration,
          cueInMs: candidate.incomingStartMs,
        ),
      ],
      transitions: [
        MixProjectTransition(
          id: transitionId,
          outgoingTrackId: outgoingOccurrenceId,
          incomingTrackId: incomingOccurrenceId,
          kind: candidate.kind,
          durationMs: candidate.durationMs,
          overrides: {
            'outgoingSourceCueMs': candidate.outgoingStartMs,
            'incomingSourceCueMs': candidate.incomingStartMs,
            'candidateScore': candidate.score,
            'candidateConfidence': candidate.confidence,
            'candidateScores': candidate.scores,
            'candidateRisks': candidate.risks.map((risk) => risk.name).toList(growable: false),
            'previewProcessing': strategySpecificPreview
                ? 'strategy_specific'
                : 'reference_crossfade_fallback',
            'previewFallback': !strategySpecificPreview,
          },
        ),
      ],
    );
  }
}
