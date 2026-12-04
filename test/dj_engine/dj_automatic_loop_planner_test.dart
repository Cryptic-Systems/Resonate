import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/dj_engine/intelligence/dj_automatic_loop_planner.dart';

void main() {
  const planner = DjAutomaticLoopPlanner();

  DjTrackProfile profile({
    DjSectionType sectionType = DjSectionType.breakdown,
    double confidence = 0.95,
    double barConfidence = 0.95,
    List<int> downbeats = const [4000, 6000, 8000, 10000],
    int sectionStart = 3500,
    int sectionEnd = 12500,
  }) {
    return DjTrackProfile(
      songId: 'loop-test',
      durationMs: 30000,
      analysisConfidence: confidence,
      beatGrid: DjBeatGrid(
        bpm: 120,
        confidence: confidence,
        barConfidence: barConfidence,
        phraseConfidence: confidence,
        beatsPerBar: 4,
        beatsPerPhrase: 16,
        beatMs: List<int>.generate(64, (i) => i * 500),
        downbeatMs: downbeats,
      ),
      sections: [
        DjSection(
          type: sectionType,
          startMs: sectionStart,
          endMs: sectionEnd,
          confidence: confidence,
        ),
      ],
    );
  }

  test('selects a two-bar loop on a confident breakdown downbeat', () {
    final result = planner.plan(
      profile: profile(),
      currentPositionMs: 3800,
      transitionKind: DjTransitionKind.breakdownDrop,
    );

    expect(result, isNotNull);
    expect(result!.startMs, 4000);
    expect(result.endMs, 8000);
    expect(result.triggerAtMs, result.startMs);
    expect(result.bars, 2);
    expect(result.durationMs, 4000);
    expect(result.sectionType, DjSectionType.breakdown);
  });

  test('falls back to one bar when two bars exceed the section boundary', () {
    final result = planner.plan(
      profile: profile(sectionEnd: 6500),
      currentPositionMs: 3800,
      transitionKind: DjTransitionKind.breakdownDrop,
    );

    expect(result, isNotNull);
    expect(result!.startMs, 4000);
    expect(result.endMs, 6000);
    expect(result.bars, 1);
  });

  test('does not loop ordinary sections for unrelated transition types', () {
    expect(
      planner.plan(
        profile: profile(sectionType: DjSectionType.verse),
        currentPositionMs: 3800,
        transitionKind: DjTransitionKind.breakdownDrop,
      ),
      isNull,
    );
    expect(
      planner.plan(
        profile: profile(),
        currentPositionMs: 3800,
        transitionKind: DjTransitionKind.safeCrossfade,
      ),
      isNull,
    );
  });

  test('requires section, beat-grid and profile confidence', () {
    expect(
      planner.plan(
        profile: profile(confidence: 0.55),
        currentPositionMs: 3800,
        transitionKind: DjTransitionKind.breakdownDrop,
      ),
      isNull,
    );
    expect(
      planner.plan(
        profile: profile(barConfidence: 0.4),
        currentPositionMs: 3800,
        transitionKind: DjTransitionKind.breakdownDrop,
      ),
      isNull,
    );
  });

  test('rejects invalid timing and bounds loop duration', () {
    expect(
      planner.plan(
        profile: profile(),
        currentPositionMs: -1,
        transitionKind: DjTransitionKind.breakdownDrop,
      ),
      isNull,
    );
    expect(
      planner.plan(
        profile: profile(),
        currentPositionMs: 3800,
        transitionKind: DjTransitionKind.breakdownDrop,
        maxLoopDurationMs: 1000,
      ),
      isNull,
    );
  });

  test('only chooses a future downbeat inside the eligible section', () {
    final result = planner.plan(
      profile: profile(downbeats: [2000, 4000, 6000]),
      currentPositionMs: 6100,
      transitionKind: DjTransitionKind.breakdownDrop,
    );
    expect(result, isNull);
  });
}
