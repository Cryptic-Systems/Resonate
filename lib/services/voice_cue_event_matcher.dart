/// Selects the most specific manifest cue for a confirmed runtime event.
/// Event matching is intentionally exact: fuzzy phrase matching can announce a
/// semantically wrong cue. Priority resolves multiple audited candidates.
class VoiceCueEventMatcher {
  const VoiceCueEventMatcher();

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
    return candidates.isEmpty ? null : candidates.first;
  }
}
