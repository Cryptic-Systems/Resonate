import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/artist_insights.dart';

void main() {
  group('ArtistInsights', () {
    test('calculates a transparent score from listening evidence', () {
      final insights = ArtistInsights.fromStats({
        'events': 10,
        'heardTracks': 4,
        'skipped': 2,
        'averageCompletion': 0.8,
        'playedMs': 3600000,
      }, 8);
      expect(insights.score, 74);
      expect(insights.catalogCoverage, 0.5);
      expect(insights.skipRate, 0.2);
      expect(insights.listened, const Duration(hours: 1));
    });

    test('withholds score when listening sample is too small', () {
      final insights = ArtistInsights.fromStats({
        'events': 2,
        'heardTracks': 1,
        'skipped': 0,
        'averageCompletion': 1.0,
        'playedMs': 120000,
      }, 3);
      expect(insights.score, isNull);
    });

    test('handles empty evidence without division by zero', () {
      final insights = ArtistInsights.fromStats(const {}, 0);
      expect(insights.score, isNull);
      expect(insights.catalogCoverage, 0);
      expect(insights.skipRate, 0);
    });
  });
}
