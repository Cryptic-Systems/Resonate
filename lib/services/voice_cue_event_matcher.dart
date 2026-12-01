/// Selects the most specific manifest cue for a confirmed runtime event.
///
/// When several equally ranked cues are valid for the same event, selection
/// rotates through them instead of making one recording the permanent default.
/// Higher event-match priority and narrower event declarations still win.
class VoiceCueEventMatcher {
  VoiceCueEventMatcher();

  final Map<String, int> _nextCandidateByEvent = <String, int>{};

  Map<String, dynamic>? select({
    required Iterable<Map<String, dynamic>> entries,
    required String eventType,
    String? origin,
  }) {
    final normalized = eventType.trim();
    if (normalized.isEmpty) return null;

    final candidates = entries.where((entry) {
      if (entry['runtimeEnabled'] != true) return false;
      final types = entry['eventTypes'];
      if (types is! List || !types.whereType<String>().contains(normalized)) return false;
      if (origin == null) return true;
      final route = entry['routingProposal'];
      final allowed = entry['allowedOrigins'];
      switch (route) {
        case 'player_auto':
          return origin == 'playerAuto';
        case 'dj_manual':
          return origin == 'djManual';
        case 'both_contextual':
          return origin == 'playerAuto' || origin == 'djManual';
        case 'shared_system':
          return origin == 'sharedSystem';
        case 'conditional':
          if (allowed is List) return allowed.whereType<String>().contains(origin);
          return origin == 'playerAuto' || origin == 'djManual';
        default:
          return false;
      }
    }).toList();

    candidates.sort((a, b) {
      final priorityA = a['eventMatchPriority'] is int
          ? a['eventMatchPriority'] as int
          : 0;
      final priorityB = b['eventMatchPriority'] is int
          ? b['eventMatchPriority'] as int
          : 0;
      final priorityOrder = priorityB.compareTo(priorityA);
      if (priorityOrder != 0) return priorityOrder;
      final specificityA = (a['eventTypes'] as List).length;
      final specificityB = (b['eventTypes'] as List).length;
      final specificityOrder = specificityA.compareTo(specificityB);
      if (specificityOrder != 0) return specificityOrder;
      return (a['id']?.toString() ?? '').compareTo(b['id']?.toString() ?? '');
    });
    if (candidates.isEmpty) return null;

    // Rotate only within the top-ranked equivalence class. A lower-priority
    // generic cue can never displace a more specific or higher-priority cue.
    final bestPriority = candidates.first['eventMatchPriority'] is int
        ? candidates.first['eventMatchPriority'] as int
        : 0;
    final bestSpecificity = (candidates.first['eventTypes'] as List).length;
    final equallyRanked = candidates.where((entry) {
      final priority = entry['eventMatchPriority'] is int
          ? entry['eventMatchPriority'] as int
          : 0;
      final specificity = (entry['eventTypes'] as List).length;
      return priority == bestPriority && specificity == bestSpecificity;
    }).toList();

    if (equallyRanked.length == 1) return equallyRanked.first;
    // Event aliases with the same candidate pool share one rotation cursor.
    // Otherwise alternating transition event names restart at candidate zero.
    final candidateSet = candidates
        .map((entry) => entry['id']?.toString() ?? '')
        .join('|');
    final rotationKey = "${origin ?? 'any'}:$candidateSet";
    final nextIndex = _nextCandidateByEvent[rotationKey] ?? 0;
    _nextCandidateByEvent[rotationKey] = (nextIndex + 1) % equallyRanked.length;
    return equallyRanked[nextIndex % equallyRanked.length];
  }
}
