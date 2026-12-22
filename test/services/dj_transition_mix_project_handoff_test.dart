import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/dj_transition_mix_project_handoff.dart';
import 'package:resonate/services/mix_execution_plan.dart';

void main() {
  Song song(String id, String title, int durationMs) => Song(
    id: id,
    title: title,
    artist: 'Artist',
    album: 'Album',
    filePath: '/music/$id.mp3',
    duration: Duration(milliseconds: durationMs),
    dateAdded: DateTime.utc(2026, 1, 1),
  );

  const candidate = DjTransitionCandidate(
    kind: DjTransitionKind.breakdownDrop,
    outgoingStartMs: 42000,
    incomingStartMs: 12000,
    durationMs: 8000,
    score: 0.91,
    confidence: 0.88,
    scores: {'phrase': 0.9, 'energy': 0.8},
    risks: [DjRiskType.harmonicConflict],
  );

  test('preserves adjacent occurrences, source cues, strategy and duration', () {
    final project = DjTransitionMixProjectHandoff.create(
      outgoing: song('out', 'Outgoing', 180000),
      incoming: song('in', 'Incoming', 200000),
      candidate: candidate,
      projectId: 'project-1',
      outgoingOccurrenceId: 'occurrence-out',
      incomingOccurrenceId: 'occurrence-in',
      transitionId: 'transition-1',
      now: DateTime.utc(2026, 12, 22),
    );

    expect(project.tracks, hasLength(2));
    expect(project.tracks[0].songId, 'out');
    expect(project.tracks[0].cueOutMs, 50000);
    expect(project.tracks[1].songId, 'in');
    expect(project.tracks[1].cueInMs, 12000);
    expect(project.transitions, hasLength(1));
    final transition = project.transitions.single;
    expect(transition.outgoingTrackId, project.tracks[0].id);
    expect(transition.incomingTrackId, project.tracks[1].id);
    expect(transition.kind, DjTransitionKind.breakdownDrop);
    expect(transition.durationMs, 8000);
    expect(transition.overrides['outgoingSourceCueMs'], 42000);
    expect(transition.overrides['incomingSourceCueMs'], 12000);
    expect(transition.overrides['previewFallback'], false);
    expect(transition.overrides['candidateRisks'], ['harmonicConflict']);
    expect(project.toJson(), isNotEmpty);
    final execution = const MixExecutionPlanCompiler().compile(project);
    expect(execution.canRender, isTrue, reason: execution.issues.map((issue) => issue.message).join('; '));
    expect(execution.transitions.single.startMs, 42000);
    expect(execution.transitions.single.durationMs, 8000);
    expect(execution.tracks[1].sourceStartMs, 12000);
  });

  test('records fallback disclosure for non-breakdown strategies', () {
    final project = DjTransitionMixProjectHandoff.create(
      outgoing: song('out', 'Outgoing', 180000),
      incoming: song('in', 'Incoming', 200000),
      candidate: const DjTransitionCandidate(
        kind: DjTransitionKind.phraseBlend,
        outgoingStartMs: 42000,
        incomingStartMs: 12000,
        durationMs: 8000,
        score: 0.8,
        confidence: 0.8,
      ),
      projectId: 'project-2',
      outgoingOccurrenceId: 'occurrence-out',
      incomingOccurrenceId: 'occurrence-in',
      transitionId: 'transition-2',
    );

    expect(project.transitions.single.kind, DjTransitionKind.phraseBlend);
    expect(project.transitions.single.overrides['previewFallback'], true);
    expect(project.transitions.single.overrides['previewProcessing'],
        'reference_crossfade_fallback');
  });

  test('rejects a candidate whose source window exceeds either track', () {
    expect(
      () => DjTransitionMixProjectHandoff.create(
        outgoing: song('out', 'Outgoing', 49000),
        incoming: song('in', 'Incoming', 200000),
        candidate: candidate,
        projectId: 'project-3',
        outgoingOccurrenceId: 'occurrence-out',
        incomingOccurrenceId: 'occurrence-in',
        transitionId: 'transition-3',
      ),
      throwsFormatException,
    );
  });
}
