import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/dj_analysis.dart';

void main() {
  test('key confidence survives model map serialization', () {
    const analysis = DjAnalysis(
      songId: 'key-confidence-roundtrip',
      keyRoot: 4,
      keyMode: 'major',
      keyConfidence: 0.72,
    );

    final restored = DjAnalysis.fromMap(analysis.toMap());

    expect(restored.keyConfidence, closeTo(0.72, 0.0001));
    expect(restored.hasUsableKey, isTrue);
  });

  test('legacy rows without key confidence remain unknown', () {
    final restored = DjAnalysis.fromMap(<String, dynamic>{
      'song_id': 'legacy-key-row',
      'key_root': 4,
      'key_mode': 'major',
      'analysis_version': 10,
    });

    expect(restored.keyConfidence, 0);
    expect(restored.hasUsableKey, isFalse);
  });
}
