/// Structured command produced by the offline rule-based parser.
enum CompanionAction {
  similarToCurrent,
  avoidArtist,
  increaseExploration,
  decreaseExploration,
  explainSession,
  playTopRecommendation,
  excludedRequest,
  unknown,
}

class CompanionIntent {
  final CompanionAction action;
  final String raw;

  const CompanionIntent({
    required this.action,
    this.raw = '',
  });
}

/// Keyword / rule parser — no cloud model.
class LocalIntentParser {
  CompanionIntent parse(String input) {
    final t = input.trim().toLowerCase();
    if (t.isEmpty) {
      return const CompanionIntent(action: CompanionAction.unknown);
    }

    if (_any(t, const [
      'avoid',
      'skip this artist',
      'do not play',
      'dont play',
      'not this artist',
    ])) {
      return CompanionIntent(action: CompanionAction.avoidArtist, raw: input);
    }
    if (_any(t, const [
      'like this',
      'more like',
      'similar',
      'same vibe',
      'songs like',
    ])) {
      return CompanionIntent(action: CompanionAction.similarToCurrent, raw: input);
    }
    if (_any(t, const [
      'more adventurous',
      'more explore',
      'discover',
      'surprise me',
      'less familiar',
    ])) {
      return CompanionIntent(action: CompanionAction.increaseExploration, raw: input);
    }
    if (_any(t, const [
      'more familiar',
      'less adventurous',
      'safer',
      'stay familiar',
    ])) {
      return CompanionIntent(action: CompanionAction.decreaseExploration, raw: input);
    }
    if (_any(t, const [
      'create mix',
      'create an intelligence mix',
      'make a mix',
      'make me a mix',
      'make me a calmer mix',
      'calmer mix',
      'relaxing mix',
      'mix for me',
      'generate a mix',
      'build a mix',
      'evolve mix',
      'evolve the mix',
      'evolve my mix',
      'refine mix',
      'improve mix',
      'edit mix',
      'edit my mix',
      'rebuild mix',
      'rebuild my mix',
      'export',
    ])) {
      return CompanionIntent(action: CompanionAction.excludedRequest, raw: input);
    }
    if (_any(t, const ['explain', 'why', 'session', 'what are you doing'])) {
      return CompanionIntent(action: CompanionAction.explainSession, raw: input);
    }
    if (_any(t, const ['play something', 'play a song', 'start music'])) {
      return CompanionIntent(
        action: CompanionAction.playTopRecommendation,
        raw: input,
      );
    }
    if (_any(t, const ['play', 'start', 'go'])) {
      return CompanionIntent(
        action: CompanionAction.playTopRecommendation,
        raw: input,
      );
    }
    return CompanionIntent(action: CompanionAction.unknown, raw: input);
  }

  bool _any(String text, List<String> keys) {
    for (final k in keys) {
      if (text.contains(k)) return true;
    }
    return false;
  }
}
