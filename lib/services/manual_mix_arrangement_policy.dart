import '../models/mix_project.dart';

/// Guards occurrence-level arrangement edits against locked track positions.
abstract final class ManualMixArrangementPolicy {
  static bool canRemove(List<MixProjectTrack> tracks, int index) =>
      index >= 0 && index < tracks.length && !tracks[index].locked;

  /// [newIndex] is the final list index after Flutter's insertion-index
  /// adjustment. A move may not cross or displace another locked occurrence.
  static bool canMove(
    List<MixProjectTrack> tracks, {
    required int oldIndex,
    required int newIndex,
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
    return true;
  }
}
