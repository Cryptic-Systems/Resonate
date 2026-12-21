import '../models/mix_project.dart';

/// Guards occurrence arrangement edits against locked tracks and transitions.
abstract final class ManualMixArrangementPolicy {
  static bool canRemove(
    List<MixProjectTrack> tracks,
    int index, {
    List<MixProjectTransition> transitions = const [],
  }) {
    if (index < 0 || index >= tracks.length || tracks[index].locked) {
      return false;
    }
    final occurrenceId = tracks[index].id;
    return !transitions.any((transition) =>
        transition.locked &&
        (transition.outgoingTrackId == occurrenceId ||
            transition.incomingTrackId == occurrenceId));
  }

  /// [newIndex] is the final list index after Flutter's insertion-index
  /// adjustment. A move cannot cross locked tracks or break a locked pair.
  static bool canMove(
    List<MixProjectTrack> tracks, {
    required int oldIndex,
    required int newIndex,
    List<MixProjectTransition> transitions = const [],
  }) {
    if (oldIndex < 0 ||
        oldIndex >= tracks.length ||
        newIndex < 0 ||
        newIndex >= tracks.length ||
        tracks[oldIndex].locked) {
      return false;
    }
    if (oldIndex == newIndex) return true;
    final first = oldIndex < newIndex ? oldIndex : newIndex;
    final last = oldIndex > newIndex ? oldIndex : newIndex;
    for (var index = first; index <= last; index++) {
      if (index != oldIndex && tracks[index].locked) return false;
    }

    final reordered = List<MixProjectTrack>.of(tracks);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);
    for (final transition in transitions.where((item) => item.locked)) {
      final outgoingIndex = reordered.indexWhere(
        (track) => track.id == transition.outgoingTrackId,
      );
      final incomingIndex = reordered.indexWhere(
        (track) => track.id == transition.incomingTrackId,
      );
      if (outgoingIndex < 0 || incomingIndex != outgoingIndex + 1) {
        return false;
      }
    }
    return true;
  }
}
