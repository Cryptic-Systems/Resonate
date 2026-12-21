import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/mix_project.dart';
import 'package:resonate/services/manual_mix_transition_studio_policy.dart';
import 'package:resonate/services/mix_execution_plan.dart';

void main() {
  MixProject project({bool includeIncoming = true, bool existingTransition = false}) {
    final createdAt = DateTime.utc(2026, 12, 21);
    return MixProject(
      id: 'studio-handoff',
      name: 'Studio handoff',
      createdAt: createdAt,
      rendererVersion: 'test-renderer',
      settings: const MixProjectSettings(transitionDurationMs: 6000),
      tracks: [
        MixProjectTrack(
          id: 'opening',
          songId: 'song-opening',
          title: 'Opening',
          artist: 'Artist',
          album: 'Album',
          durationMs: 56000,
          cueOutMs: 56000,
        ),
        MixProjectTrack(
          id: 'outgoing',
          songId: 'song-outgoing',
          title: 'Outgoing',
          artist: 'Artist',
          album: 'Album',
          durationMs: 180000,
          cueInMs: 1000,
          gainDb: -2,
          playbackRate: 1.25,
        ),
        MixProjectTrack(
          id: 'incoming',
          songId: 'song-incoming',
          title: 'Incoming',
          artist: 'Artist',
          album: 'Album',
          durationMs: 200000,
          cueOutMs: existingTransition ? 7000 : null,
          included: includeIncoming,
          playbackRate: 0.8,
        ),
      ],
      transitions: existingTransition
          ? [
              MixProjectTransition(
                id: 'existing-outgoing-incoming',
                outgoingTrackId: 'outgoing',
                incomingTrackId: 'incoming',
                kind: DjTransitionKind.safeCrossfade,
                durationMs: 6000,
                locked: false,
                overrides: const {'crossfadeCurve': 'linear'},
                sfxCues: const [
                  MixProjectSfxCue(
                    assetId: 'whooshes-whoosh-medium-medium-f044a68bb4',
                    offsetMs: 500,
                    gain: 0.08,
                  ),
                ],
              ),
            ]
          : const [],
    );
  }

  const candidate = DjTransitionCandidate(
    kind: DjTransitionKind.breakdownDrop,
    outgoingStartMs: 100000,
    incomingStartMs: 5000,
    durationMs: 6000,
    score: 0.92,
    confidence: 0.88,
  );

  test('applies source cue positions and timeline overlap with playback-rate conversion', () {
    final original = project();
    final plan = const MixExecutionPlanCompiler().compile(original);
    final outgoingPlan = plan.tracks.singleWhere(
      (track) => track.occurrenceId == 'outgoing',
    );

    final updated = ManualMixTransitionStudioPolicy.apply(
      project: original,
      outgoingOccurrenceId: 'outgoing',
      incomingOccurrenceId: 'incoming',
      candidate: candidate,
      outgoingOutputStartMs: outgoingPlan.outputStartMs,
      newTransitionId: 'new-transition',
    );

    final outgoing = updated.tracks[1];
    final incoming = updated.tracks[2];
    final transition = updated.transitions.single;
    expect(outgoing.cueInMs, 1000);
    expect(outgoing.cueOutMs, 107500);
    expect(outgoing.gainDb, -2);
    expect(outgoing.playbackRate, 1.25);
    expect(incoming.cueInMs, 5000);
    expect(incoming.cueOutMs, isNull);
    expect(incoming.timelineStartMs, 129200);
    expect(transition.kind, DjTransitionKind.breakdownDrop);
    expect(transition.startMs, 129200);
    expect(transition.durationMs, 6000);

    final updatedPlan = const MixExecutionPlanCompiler().compile(updated);
    final plannedTransition = updatedPlan.transitions.singleWhere(
      (item) => item.outgoingOccurrenceId == 'outgoing',
    );
    expect(plannedTransition.startMs, 129200);
    expect(plannedTransition.durationMs, 6000);
    expect(plannedTransition.kind, DjTransitionKind.breakdownDrop);
    expect(
      updatedPlan.issues.where((issue) =>
          issue.code == 'transition_exceeds_outgoing_window' ||
          issue.code == 'transition_exceeds_incoming_window'),
      isEmpty,
    );
  });

  test('replaces the existing pair transition while preserving lock and overrides', () {
    final original = project(existingTransition: true);
    final plan = const MixExecutionPlanCompiler().compile(original);
    final outgoingPlan = plan.tracks.singleWhere(
      (track) => track.occurrenceId == 'outgoing',
    );

    final updated = ManualMixTransitionStudioPolicy.apply(
      project: original,
      outgoingOccurrenceId: 'outgoing',
      incomingOccurrenceId: 'incoming',
      candidate: candidate,
      outgoingOutputStartMs: outgoingPlan.outputStartMs,
      newTransitionId: 'unused-new-id',
    );

    expect(updated.transitions, hasLength(1));
    expect(updated.transitions.single.id, 'existing-outgoing-incoming');
    expect(updated.transitions.single.locked, isFalse);
    expect(updated.transitions.single.overrides['crossfadeCurve'], 'linear');
    expect(updated.transitions.single.sfxCues.single.offsetMs, 500);
  });

  test('rejects changes to a locked transition', () {
    final original = project(existingTransition: true);
    final locked = MixProject(
      id: original.id,
      name: original.name,
      createdAt: original.createdAt,
      tracks: original.tracks,
      transitions: [
        MixProjectTransition(
          id: 'locked-pair',
          outgoingTrackId: 'outgoing',
          incomingTrackId: 'incoming',
          kind: DjTransitionKind.safeCrossfade,
          durationMs: 6000,
          locked: true,
        ),
      ],
      settings: original.settings,
    );
    final plan = const MixExecutionPlanCompiler().compile(locked);
    final outgoingPlan = plan.tracks.singleWhere(
      (track) => track.occurrenceId == 'outgoing',
    );
    expect(
      () => ManualMixTransitionStudioPolicy.apply(
        project: locked,
        outgoingOccurrenceId: 'outgoing',
        incomingOccurrenceId: 'incoming',
        candidate: candidate,
        outgoingOutputStartMs: outgoingPlan.outputStartMs,
        newTransitionId: 'unused-new-id',
      ),
      throwsArgumentError,
    );
  });

  test('replaces existing SFX when the approved audition includes a new cue', () {
    final original = project(existingTransition: true);
    final plan = const MixExecutionPlanCompiler().compile(original);
    final outgoingPlan = plan.tracks.singleWhere(
      (track) => track.occurrenceId == 'outgoing',
    );
    final replacement = const MixProjectSfxCue(
      assetId: 'whooshes-whoosh-medium-medium-f044a68bb4',
      offsetMs: 1200,
      gain: 0.1,
      fadeInMs: 100,
      fadeOutMs: 200,
    );

    final updated = ManualMixTransitionStudioPolicy.apply(
      project: original,
      outgoingOccurrenceId: 'outgoing',
      incomingOccurrenceId: 'incoming',
      candidate: candidate,
      outgoingOutputStartMs: outgoingPlan.outputStartMs,
      newTransitionId: 'unused-new-id',
      sfxCue: replacement,
    );

    expect(updated.transitions.single.sfxCues, [replacement]);
  });

  test('extends a too-short incoming source window to cover the approved blend', () {
    final original = project(existingTransition: true);
    final plan = const MixExecutionPlanCompiler().compile(original);
    final outgoingPlan = plan.tracks.singleWhere(
      (track) => track.occurrenceId == 'outgoing',
    );

    final updated = ManualMixTransitionStudioPolicy.apply(
      project: original,
      outgoingOccurrenceId: 'outgoing',
      incomingOccurrenceId: 'incoming',
      candidate: candidate,
      outgoingOutputStartMs: outgoingPlan.outputStartMs,
      newTransitionId: 'unused-new-id',
    );

    expect(updated.tracks[2].cueOutMs, 9800);
  });

  test('rejects non-adjacent, excluded and out-of-source candidates', () {
    final original = project();
    final plan = const MixExecutionPlanCompiler().compile(original);
    final outgoingPlan = plan.tracks.singleWhere(
      (track) => track.occurrenceId == 'outgoing',
    );

    expect(
      () => ManualMixTransitionStudioPolicy.apply(
        project: original,
        outgoingOccurrenceId: 'opening',
        incomingOccurrenceId: 'incoming',
        candidate: candidate,
        outgoingOutputStartMs: 0,
        newTransitionId: 'bad-transition',
      ),
      throwsArgumentError,
    );

    final excluded = project(includeIncoming: false);
    expect(
      () => ManualMixTransitionStudioPolicy.apply(
        project: excluded,
        outgoingOccurrenceId: 'outgoing',
        incomingOccurrenceId: 'incoming',
        candidate: candidate,
        outgoingOutputStartMs: outgoingPlan.outputStartMs,
        newTransitionId: 'bad-transition',
      ),
      throwsArgumentError,
    );

    const outsideTrack = DjTransitionCandidate(
      kind: DjTransitionKind.beatBlend,
      outgoingStartMs: 179000,
      incomingStartMs: 198000,
      durationMs: 6000,
      score: 0.9,
      confidence: 0.9,
    );
    expect(
      () => ManualMixTransitionStudioPolicy.apply(
        project: original,
        outgoingOccurrenceId: 'outgoing',
        incomingOccurrenceId: 'incoming',
        candidate: outsideTrack,
        outgoingOutputStartMs: outgoingPlan.outputStartMs,
        newTransitionId: 'bad-transition',
      ),
      throwsArgumentError,
    );
  });
}
