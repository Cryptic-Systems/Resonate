class ArtistInsights {
  const ArtistInsights({
    required this.eventCount,
    required this.heardTracks,
    required this.libraryTracks,
    required this.averageCompletion,
    required this.skipRate,
    required this.listened,
    required this.score,
  });

  final int eventCount;
  final int heardTracks;
  final int libraryTracks;
  final double averageCompletion;
  final double skipRate;
  final Duration listened;
  final int? score;

  double get catalogCoverage => libraryTracks == 0
      ? 0
      : (heardTracks / libraryTracks).clamp(0.0, 1.0).toDouble();

  factory ArtistInsights.fromStats(Map<String, dynamic> stats, int libraryTracks) {
    final events = (stats['events'] as num?)?.toInt() ?? 0;
    final heard = (stats['heardTracks'] as num?)?.toInt() ?? 0;
    final skipped = (stats['skipped'] as num?)?.toInt() ?? 0;
    final completion = ((stats['averageCompletion'] as num?)?.toDouble() ?? 0)
        .clamp(0.0, 1.0).toDouble();
    final skipRate = events == 0 ? 0.0 : (skipped / events).clamp(0.0, 1.0).toDouble();
    final coverage = libraryTracks == 0 ? 0.0 : (heard / libraryTracks).clamp(0.0, 1.0).toDouble();
    // A score is deliberately withheld until there is a minimally useful sample.
    // Weights: completion 55%, non-skip rate 25%, catalogue coverage 20%.
    final score = events < 3
        ? null
        : (100 * (completion * 0.55 + (1 - skipRate) * 0.25 + coverage * 0.20)).round().clamp(0, 100).toInt();
    return ArtistInsights(
      eventCount: events,
      heardTracks: heard,
      libraryTracks: libraryTracks,
      averageCompletion: completion,
      skipRate: skipRate,
      listened: Duration(milliseconds: (stats['playedMs'] as num?)?.toInt() ?? 0),
      score: score,
    );
  }
}
