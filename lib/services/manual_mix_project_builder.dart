import '../models/mix_project.dart';

/// Builds a validated manual project snapshot without touching playback or
/// library records. Existing transition decisions survive only while their
/// exact occurrence pair remains adjacent and in the same order.
class ManualMixProjectBuilder {
  const ManualMixProjectBuilder();

  MixProject build({
    required String id,
    required String name,
    required DateTime createdAt,
    required DateTime modifiedAt,
    required List<MixProjectTrack> tracks,
    MixProject? existing,
    required String Function() newTransitionId,
  }) {
    final previousByPair = <String, MixProjectTransition>{
      for (final transition
          in existing?.transitions ?? const <MixProjectTransition>[])
        _pairKey(transition.outgoingTrackId, transition.incomingTrackId):
            transition,
    };

    // Reserve IDs for every transition that will survive before generating
    // IDs for new adjacencies. This prevents an early generated ID from
    // colliding with a preserved transition encountered later in the list.
    final preservedByCurrentPair = <String, MixProjectTransition>{};
    final reservedTransitionIds = <String>{
      ...tracks.map((track) => track.id),
      for (final transition
          in existing?.transitions ?? const <MixProjectTransition>[])
        transition.id,
    };
    for (var index = 0; index + 1 < tracks.length; index++) {
      final pair = _pairKey(tracks[index].id, tracks[index + 1].id);
      final preserved = previousByPair[pair];
      if (preserved != null) {
        preservedByCurrentPair[pair] = preserved;
      }
    }

    final transitions = <MixProjectTransition>[];
    final transitionIds = <String>{};
    for (var index = 0; index + 1 < tracks.length; index++) {
      final outgoing = tracks[index];
      final incoming = tracks[index + 1];
      final pair = _pairKey(outgoing.id, incoming.id);
      final preserved = preservedByCurrentPair[pair];
      if (preserved != null) {
        if (!transitionIds.add(preserved.id)) {
          throw StateError('Preserved transition IDs must be unique.');
        }
        transitions.add(preserved);
        continue;
      }
      final transitionId = newTransitionId();
      if (transitionId.trim().isEmpty ||
          reservedTransitionIds.contains(transitionId) ||
          !transitionIds.add(transitionId)) {
        throw StateError(
          'The transition ID generator must return unique, non-empty IDs.',
        );
      }
      transitions.add(MixProjectTransition(
        id: transitionId,
        outgoingTrackId: outgoing.id,
        incomingTrackId: incoming.id,
        durationMs: 6000,
      ));
    }

    // Automation belongs to its target track/transition. Remove only lanes
    // whose owner no longer exists after the arrangement changed; global and
    // still-valid lanes remain intact.
    final validAutomationTargets = <String>{
      'global',
      ...tracks.map((track) => track.id),
      ...transitions.map((transition) => transition.id),
    };
    final automation = (existing?.automation ?? const <MixAutomationLane>[])
        .where((lane) => validAutomationTargets.contains(lane.targetId))
        .toList(growable: false);

    return MixProject(
      id: existing?.id ?? id,
      name: name,
      createdAt: existing?.createdAt ?? createdAt,
      modifiedAt: modifiedAt.isBefore(existing?.createdAt ?? createdAt)
          ? (existing?.createdAt ?? createdAt)
          : modifiedAt,
      creationMode: MixCreationMode.manual,
      revision: existing?.revision ?? 1,
      tracks: tracks,
      transitions: transitions,
      settings: existing?.settings ?? const MixProjectSettings(),
      automation: automation,
      analysisSnapshotVersion: existing?.analysisSnapshotVersion ?? 1,
      rendererVersion: existing?.rendererVersion ?? 'unassigned',
      exportIds: existing?.exportIds ?? const [],
      sourcePlaylistId: existing?.sourcePlaylistId,
    );
  }

  String _pairKey(String outgoingId, String incomingId) =>
      '$outgoingId\u0000$incomingId';
}
