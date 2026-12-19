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
      for (final transition in existing?.transitions ?? const <MixProjectTransition>[])
        _pairKey(transition.outgoingTrackId, transition.incomingTrackId): transition,
    };
    final transitions = <MixProjectTransition>[];
    final transitionIds = <String>{};
    for (var index = 0; index + 1 < tracks.length; index++) {
      final outgoing = tracks[index];
      final incoming = tracks[index + 1];
      final preserved = previousByPair[_pairKey(outgoing.id, incoming.id)];
      if (preserved != null) {
        transitionIds.add(preserved.id);
        transitions.add(preserved);
        continue;
      }
      final transitionId = newTransitionId();
      if (transitionId.trim().isEmpty || !transitionIds.add(transitionId)) {
        throw StateError('The transition ID generator must return unique, non-empty IDs.');
      }
      transitions.add(MixProjectTransition(
        id: transitionId,
        outgoingTrackId: outgoing.id,
        incomingTrackId: incoming.id,
        durationMs: 6000,
      ));
    }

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
      automation: existing?.automation ?? const [],
      analysisSnapshotVersion: existing?.analysisSnapshotVersion ?? 1,
      rendererVersion: existing?.rendererVersion ?? 'unassigned',
      exportIds: existing?.exportIds ?? const [],
      sourcePlaylistId: existing?.sourcePlaylistId,
    );
  }

  String _pairKey(String outgoingId, String incomingId) =>
      '$outgoingId\u0000$incomingId';
}
