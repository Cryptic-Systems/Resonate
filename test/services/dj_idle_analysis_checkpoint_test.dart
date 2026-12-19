import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/dj_idle_analysis_service.dart';

void main() {
  group('DjIdleAnalysisCheckpoint', () {
    test('fingerprint is deterministic and order-sensitive', () {
      expect(
        DjIdleAnalysisCheckpoint.fingerprint(['a', 'b', 'c']),
        DjIdleAnalysisCheckpoint.fingerprint(['a', 'b', 'c']),
      );
      expect(
        DjIdleAnalysisCheckpoint.fingerprint(['a', 'b', 'c']),
        isNot(DjIdleAnalysisCheckpoint.fingerprint(['b', 'a', 'c'])),
      );
    });

    test('resumes immediately after the last committed song', () {
      expect(DjIdleAnalysisCheckpoint.resumeIndex(
        orderedSongIds: ['a', 'b', 'c', 'd'],
        currentFingerprint: 'same',
        storedFingerprint: 'same',
        lastSongId: 'b',
      ), 2);
    });

    test('restarts when the library changes or cursor disappears', () {
      expect(DjIdleAnalysisCheckpoint.resumeIndex(
        orderedSongIds: ['a', 'b'],
        currentFingerprint: 'new',
        storedFingerprint: 'old',
        lastSongId: 'a',
      ), 0);
      expect(DjIdleAnalysisCheckpoint.resumeIndex(
        orderedSongIds: ['a', 'b'],
        currentFingerprint: 'same',
        storedFingerprint: 'same',
        lastSongId: 'missing',
      ), 0);
    });
  });
}
