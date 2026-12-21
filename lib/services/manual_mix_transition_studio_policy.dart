import '../dj_engine/core/dj_types.dart';
import '../models/mix_project.dart';

/// Applies an approved Transition Studio audition to the canonical mix project.
///
/// Candidate cue positions are source-file positions. The transition start is
/// derived in output-timeline time using the outgoing occurrence's playback
/// rate, so the editor and execution-plan compiler agree on the overlap.
abstract final class ManualMixTransitionStudioPolicy {
  static MixProject apply({
    required MixProject project,
    required String outgoingOccurrenceId,
    required String incomingOccurrenceId,
    required DjTransitionCandidate candidate,
    required int outgoingOutputStartMs,
    required String newTransitionId,
    MixProjectSfxCue? sfxCue,
  }) {
    final outgoingIndex = project.tracks.indexWhere(
      (track) => track.id == outgoingOccurrenceId,
    );
    final incomingIndex = project.tracks.indexWhere(
      (track) => track.id == incomingOccurrenceId,
    );
    if (outgoingIndex < 0 || incomingIndex != outgoingIndex + 1) {
      throw ArgumentError(
        'Transition Studio can only update two adjacent project occurrences.',
      );
    }
    if (outgoingOutputStartMs < 0 ||
        candidate.durationMs < 2000 ||
        candidate.durationMs > 15000 ||
        candidate.outgoingStartMs < 0 ||
        candidate.incomingStartMs < 0) {
      throw ArgumentError('The approved transition has invalid timing.');
    }

    final outgoing = project.tracks[outgoingIndex];
    final incoming = project.tracks[incomingIndex];
    if (!outgoing.included || !incoming.included) {
      throw ArgumentError('Both transition occurrences must be included in the mix.');
    }

    final outgoingSourceDuration = (candidate.durationMs * outgoing.playbackRate).round();
    final incomingSourceDuration = (candidate.durationMs * incoming.playbackRate).round();
    final outgoingCueOut = candidate.outgoingStartMs + outgoingSourceDuration;
    final incomingRequiredCueOut = candidate.incomingStartMs + incomingSourceDuration;
    if (candidate.outgoingStartMs < outgoing.cueInMs ||
        outgoingCueOut <= candidate.outgoingStartMs ||
        outgoingCueOut > outgoing.durationMs ||
        incomingRequiredCueOut <= candidate.incomingStartMs ||
        incomingRequiredCueOut > incoming.durationMs) {
      throw ArgumentError(
        'The approved preview window falls outside one of the selected source tracks.',
      );
    }

    final transitionStartMs = outgoingOutputStartMs +
        ((candidate.outgoingStartMs - outgoing.cueInMs) /
                outgoing.playbackRate)
            .round();
    if (transitionStartMs < 0) {
      throw ArgumentError('The approved transition resolves before the mix timeline.');
    }

    final existingIndex = project.transitions.indexWhere(
      (transition) =>
          transition.outgoingTrackId == outgoingOccurrenceId &&
          transition.incomingTrackId == incomingOccurrenceId,
    );
    final existing = existingIndex < 0
        ? null
        : project.transitions[existingIndex];
    final sfxCues = sfxCue == null
        ? (existing?.sfxCues ?? const <MixProjectSfxCue>[])
        : <MixProjectSfxCue>[sfxCue];
    for (final cue in sfxCues) {
      cue.validate(transitionDurationMs: candidate.durationMs);
    }

    final updatedOutgoing = MixProjectTrack(
      id: outgoing.id,
      songId: outgoing.songId,
      title: outgoing.title,
      artist: outgoing.artist,
      album: outgoing.album,
      durationMs: outgoing.durationMs,
      sourceFingerprint: outgoing.sourceFingerprint,
      timelineStartMs: outgoing.timelineStartMs,
      cueInMs: outgoing.cueInMs,
      cueOutMs: outgoingCueOut,
      gainDb: outgoing.gainDb,
      playbackRate: outgoing.playbackRate,
      included: outgoing.included,
      locked: outgoing.locked,
    );
    final incomingCueOut = incoming.cueOutMs == null
        ? null
        : (incoming.cueOutMs! < incomingRequiredCueOut
            ? incomingRequiredCueOut
            : incoming.cueOutMs);
    final updatedIncoming = MixProjectTrack(
      id: incoming.id,
      songId: incoming.songId,
      title: incoming.title,
      artist: incoming.artist,
      album: incoming.album,
      durationMs: incoming.durationMs,
      sourceFingerprint: incoming.sourceFingerprint,
      timelineStartMs: transitionStartMs,
      cueInMs: candidate.incomingStartMs,
      cueOutMs: incomingCueOut,
      gainDb: incoming.gainDb,
      playbackRate: incoming.playbackRate,
      included: incoming.included,
      locked: incoming.locked,
    );

    final transition = MixProjectTransition(
      id: existing?.id ?? newTransitionId,
      outgoingTrackId: outgoingOccurrenceId,
      incomingTrackId: incomingOccurrenceId,
      kind: candidate.kind,
      startMs: transitionStartMs,
      durationMs: candidate.durationMs,
      locked: existing?.locked ?? false,
      sfxCues: sfxCues,
      overrides: existing?.overrides ?? const <String, Object?>{},
    );
    final tracks = List<MixProjectTrack>.of(project.tracks)
      ..[outgoingIndex] = updatedOutgoing
      ..[incomingIndex] = updatedIncoming;
    final transitions = List<MixProjectTransition>.of(project.transitions);
    if (existingIndex < 0) {
      transitions.add(transition);
    } else {
      transitions[existingIndex] = transition;
    }

    return MixProject(
      id: project.id,
      name: project.name,
      createdAt: project.createdAt,
      modifiedAt: DateTime.now().toUtc(),
      creationMode: project.creationMode,
      revision: project.revision,
      tracks: tracks,
      transitions: transitions,
      settings: project.settings,
      automation: project.automation,
      analysisSnapshotVersion: project.analysisSnapshotVersion,
      rendererVersion: project.rendererVersion,
      exportIds: project.exportIds,
      sourcePlaylistId: project.sourcePlaylistId,
    );
  }
}
