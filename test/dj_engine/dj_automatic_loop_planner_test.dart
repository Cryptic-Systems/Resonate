import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/dj_engine/intelligence/dj_automatic_loop_planner.dart';

void main() {
  const planner = DjAutomaticLoopPlanner();

  DjTrackProfile profile({
    DjSectionType sectionType = DjSectionType.breakdown,
    double confidence = 0.95,
    double bpm = 120,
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
        bpm: bpm,
        confidence: confidence,
        barConfidence: barConfidence,
        downbeatConfidence: confidence,
        phraseConfidence: confidence,
        beatsPerBar: 4,
        beatsPerPhrase: 16,
        beatMs: List<int>.generate(24, (i) => (i * 60000 / bpm).round()),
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

  test('allows a complete two-bar loop longer than eight seconds at slow tempo', () {
    final result = planner.plan(
      profile: profile(
        bpm: 50,
        downbeats: const [9600, 19200],
        sectionStart: 9000,
        sectionEnd: 25000,
      ),
      currentPositionMs: 9000,
      transitionKind: DjTransitionKind.breakdownDrop,
    );

    expect(result, isNotNull);
    expect(result!.bars, 2);
    expect(result.startMs, 9600);
    expect(result.endMs, 19200);
    expect(result.durationMs, 9600);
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


  test('requires trustworthy downbeat confidence and ordered beat timing', () {
    final source = profile();
    final weakGrid = DjBeatGrid(
      bpm: 120,
      confidence: 0.95,
      barConfidence: 0.95,
      downbeatConfidence: 0.4,
      phraseConfidence: 0.95,
      beatsPerBar: 4,
      beatsPerPhrase: 16,
      beatMs: List<int>.generate(64, (i) => i * 500),
      downbeatMs: const [4000, 6000, 8000, 10000],
    );
    expect(
      planner.plan(
        profile: DjTrackProfile(
          songId: source.songId,
          durationMs: source.durationMs,
          analysisConfidence: 0.95,
          beatGrid: weakGrid,
          sections: source.sections,
        ),
        currentPositionMs: 3800,
        transitionKind: DjTransitionKind.breakdownDrop,
      ),
      isNull,
    );

    final invalidGrid = DjBeatGrid(
      bpm: 120,
      confidence: 0.95,
      barConfidence: 0.95,
      downbeatConfidence: 0.95,
      phraseConfidence: 0.95,
      beatsPerBar: 4,
      beatsPerPhrase: 16,
      beatMs: const [0, 500, 1000, 1500, 2000, 2500, 3000, 3500, 4000, 4500, 5000, 5500, 6000, 6500, 7000, 7500, 7000],
      downbeatMs: const [4000, 6000, 8000, 10000],
    );
    expect(
      planner.plan(
        profile: DjTrackProfile(
          songId: 'invalid-grid',
          durationMs: 30000,
          analysisConfidence: 0.95,
          beatGrid: invalidGrid,
          sections: source.sections,
        ),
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
