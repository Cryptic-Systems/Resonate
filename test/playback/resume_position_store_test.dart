import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/playback/resume_position_store.dart';

void main() {
  group('ResumePositionStore.shouldResume', () {
    test('explicit history resume overrides start-from-zero Mode policy', () {
      expect(
        ResumePositionStore.shouldResume(
          resumeRequested: true,
          modeAllowsPreciseResume: false,
          explicitPositionProvided: true,
          positionMs: 42000,
        ),
        isTrue,
      );
    });

    test('implicit resume still requires Mode precise-resume permission', () {
      expect(
        ResumePositionStore.shouldResume(
          resumeRequested: true,
          modeAllowsPreciseResume: false,
          explicitPositionProvided: false,
          positionMs: 42000,
        ),
        isFalse,
      );
    });

    test('Mode precise-resume accepts a stored checkpoint', () {
      expect(
        ResumePositionStore.shouldResume(
          resumeRequested: true,
          modeAllowsPreciseResume: true,
          explicitPositionProvided: false,
          positionMs: 42000,
        ),
        isTrue,
      );
    });

    test('does not resume a checkpoint below the useful-position threshold', () {
      expect(
        ResumePositionStore.shouldResume(
          resumeRequested: true,
          modeAllowsPreciseResume: true,
          explicitPositionProvided: true,
          positionMs: ResumePositionStore.minUsefulMs,
        ),
        isFalse,
      );
    });

    test('does not resume when the caller did not request resume', () {
      expect(
        ResumePositionStore.shouldResume(
          resumeRequested: false,
          modeAllowsPreciseResume: true,
          explicitPositionProvided: true,
          positionMs: 42000,
        ),
        isFalse,
      );
    });
  });
}
