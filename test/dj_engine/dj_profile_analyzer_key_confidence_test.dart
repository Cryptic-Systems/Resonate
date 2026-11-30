import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/analysis/dj_profile_analyzer.dart';
import 'package:resonate/dj_engine/adapters/dj_analysis_bridge.dart';
import 'package:resonate/models/dj_analysis.dart';

void main() {
  const analyzer = DjProfileAnalyzer();

  test('legacy bridge preserves measured key confidence', () {
    final profile = const DjAnalysisBridge().fromLegacy(const DjAnalysis(
      songId: 'bridge-key-confidence',
      keyRoot: 4,
      keyMode: 'major',
      keyConfidence: 0.63,
    ));

    expect(profile.hasKey, isTrue);
    expect(profile.keyConfidence, closeTo(0.63, 0.0001));
  });

  test('profile retains measured key confidence instead of assigning a constant', () {
    final profile = analyzer.build(const DjAnalysis(
      songId: 'key-confidence',
      keyRoot: 7,
      keyMode: 'minor',
      keyConfidence: 0.58,
    ));

    expect(profile.keyRoot, 7);
    expect(profile.keyMode, 'minor');
    expect(profile.keyConfidence, closeTo(0.58, 0.0001));
  });

  test('weak key evidence is not promoted into a usable profile key', () {
    final profile = analyzer.build(const DjAnalysis(
      songId: 'weak-key',
      keyRoot: 7,
      keyMode: 'minor',
      keyConfidence: 0.20,
    ));

    expect(profile.keyRoot, isNull);
    expect(profile.keyMode, isNull);
    expect(profile.keyConfidence, 0);
  });

  test('non-finite, out-of-range, and invalid-mode key evidence is rejected', () {
    for (final confidence in <double>[double.nan, double.infinity, 1.01]) {
      final profile = analyzer.build(DjAnalysis(
        songId: 'invalid-key-confidence',
        keyRoot: 7,
        keyMode: 'minor',
        keyConfidence: confidence,
      ));
      expect(profile.keyRoot, isNull);
      expect(profile.keyMode, isNull);
      expect(profile.keyConfidence, 0);
    }

    final invalidMode = analyzer.build(const DjAnalysis(
      songId: 'invalid-key-mode',
      keyRoot: 7,
      keyMode: 'unknown',
      keyConfidence: 0.9,
    ));
    expect(invalidMode.keyRoot, isNull);
    expect(invalidMode.keyMode, isNull);
  });
}
