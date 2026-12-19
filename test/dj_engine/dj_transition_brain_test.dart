import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/dj_engine.dart';
import 'package:resonate/dj_engine/core/dj_policy.dart';

void main() {
  const engine = DjEngine();

  DjTrackProfile track({
    required String id,
    double bpm = 128,
    int key = 0,
    double energy = 0.7,
    DjSectionType section = DjSectionType.outro,
    double sectionConfidence = 0.9,
    List<DjSilenceRegion> silenceRegions = const [],
    List<DjTimePoint> riskyPoints = const [],
    List<DjEnergyPoint>? energyCurve,
    Map<String, dynamic>? psychicAnalysis,
  }) {
    return DjTrackProfile(
      songId: id,
      durationMs: 240000,
      beatGrid: DjBeatGrid(
        bpm: bpm,
        confidence: 0.95,
        firstBeatMs: 0,
        beatMs: const [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
      ),
      keyRoot: key,
      keyMode: 'minor',
      keyConfidence: 0.9,
      sections: [
        DjSection(type: section, startMs: 220000, endMs: 240000, confidence: sectionConfidence, energy: energy),
      ],
      energyCurve: energyCurve ?? [
        DjEnergyPoint(timeMs: 220000, value: energy),
      ],
      spectrum: const DjSpectralProfile(bassDensity: 0.65, centroid: 0.5, spectralFlux: 0.5, confidence: 0.9),
      transitions: DjTransitionMarkers(
        bestIntroMs: 0,
        bestOutroMs: 220000,
        riskyPoints: riskyPoints,
      ),
      silenceRegions: silenceRegions,
      analysisConfidence: 0.9,
      psychicAnalysis: psychicAnalysis,
    );
  }

  test('sizes phrase blends from the measured musical phrase rather than an eight-second default', () {
    DjTrackProfile profile(String id, {required double bpm, required int durationMs}) {
      return DjTrackProfile(
        songId: id,
        durationMs: durationMs,
        beatGrid: DjBeatGrid(
          bpm: bpm,
          confidence: 0.95,
          firstBeatMs: 0,
          beatMs: const [0, 938, 1875, 2813, 3750, 4688, 5625, 6563],
          barConfidence: 0.95,
          phraseConfidence: 0.95,
          beatsPerPhrase: 16,
        ),
        transitions: const DjTransitionMarkers(bestIntroMs: 0, bestOutroMs: 220000),
        analysisConfidence: 0.95,
      );
    }

    final candidates = engine.brain.generate(
      outgoing: profile('slow-out', bpm: 64, durationMs: 300000),
      incoming: profile('slow-in', bpm: 64, durationMs: 240000),
      outgoingPositionMs: 210000,
    );
    final phrase = candidates.firstWhere(
      (candidate) => candidate.kind == DjTransitionKind.phraseBlend,
    );

    // At 64 BPM, a 16-beat phrase is 15 seconds. A two-phrase blend is 30s.
    expect(phrase.durationMs, 30000);
  });

  test('safe fallback preserves an explicitly requested long duration', () {
    final weakOutgoing = DjTrackProfile(
      songId: 'weak-outgoing',
      durationMs: 300000,
      analysisConfidence: 0.1,
    );
    final weakIncoming = DjTrackProfile(
      songId: 'weak-incoming',
      durationMs: 240000,
      analysisConfidence: 0.1,
    );

    final fallback = engine.brain.choose(
      outgoing: weakOutgoing,
      incoming: weakIncoming,
      outgoingPositionMs: 210000,
      preferredDurationMs: 30000,
      maxDurationMs: 60000,
    );

    expect(fallback.kind, DjTransitionKind.safeCrossfade);
    expect(fallback.durationMs, 30000);
  });

  test('trusted near-tail PCM silence becomes the outgoing transition cue', () {
    final outgoing = track(
      id: 'outgoing-tail-silence',
      silenceRegions: const [
        DjSilenceRegion(
          startMs: 225000,
          endMs: 238500,
          minimumDbfs: -62,
          confidence: 0.91,
        ),
      ],
    );
    final incoming = track(id: 'incoming');
    final candidates = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 210000,
    );

    expect(candidates, isNotEmpty);
    expect(candidates.every((candidate) => candidate.outgoingStartMs == 225000), isTrue);
  });

  test('mid-track or weak silence cannot pull the transition forward', () {
    final outgoing = track(
      id: 'outgoing-weak-silence',
      silenceRegions: const [
        DjSilenceRegion(
          startMs: 180000,
          endMs: 190000,
          minimumDbfs: -62,
          confidence: 0.95,
        ),
        DjSilenceRegion(
          startMs: 225000,
          endMs: 238500,
          minimumDbfs: -62,
          confidence: 0.50,
        ),
      ],
    );
    final candidates = engine.brain.generate(
      outgoing: outgoing,
      incoming: track(id: 'incoming'),
      outgoingPositionMs: 210000,
    );

    expect(candidates, isNotEmpty);
    expect(candidates.every((candidate) => candidate.outgoingStartMs == 220000), isTrue);
  });

  test('silence cue already passed cannot trigger a transition', () {
    final outgoing = track(
      id: 'outgoing-past-silence',
      silenceRegions: const [
        DjSilenceRegion(
          startMs: 225000,
          endMs: 238500,
          minimumDbfs: -62,
          confidence: 0.91,
        ),
      ],
    );
    final candidates = engine.brain.generate(
      outgoing: outgoing,
      incoming: track(id: 'incoming'),
      outgoingPositionMs: 226000,
    );

    expect(candidates, isNotEmpty);
    expect(candidates.every((candidate) => candidate.outgoingStartMs == 226000), isTrue);
  });

  test('automatic candidates never enter deep into the incoming track', () {
    final outgoing = track(id: 'outgoing');
    final incoming = DjTrackProfile(
      songId: 'incoming-with-late-breakdown',
      durationMs: 240000,
      beatGrid: const DjBeatGrid(
        bpm: 128, confidence: 0.95, firstBeatMs: 0,
        beatMs: [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
        downbeatMs: [0, 1875], downbeatConfidence: 0.9,
        barConfidence: 0.9, phraseConfidence: 0.9,
      ),
      sections: const [
        DjSection(type: DjSectionType.breakdown, startMs: 90000, endMs: 120000, confidence: 0.95),
        DjSection(type: DjSectionType.drop, startMs: 120000, endMs: 150000, confidence: 0.95),
      ],
      transitions: const DjTransitionMarkers(bestIntroMs: 0, bestOutroMs: 220000),
      analysisConfidence: 0.95,
    );

    final automatic = engine.brain.generate(
      outgoing: outgoing, incoming: incoming, outgoingPositionMs: 220000,
    );
    expect(automatic, isNotEmpty);
    expect(automatic.every((candidate) => candidate.incomingStartMs <= 36000), isTrue);
    expect(automatic.any((candidate) => candidate.kind == DjTransitionKind.breakdownDrop), isFalse);

    final reviewed = engine.brain.generate(
      outgoing: outgoing, incoming: incoming, outgoingPositionMs: 220000,
      allowReviewedLateCue: true,
    );
    expect(reviewed.any((candidate) =>
      candidate.kind == DjTransitionKind.breakdownDrop &&
      candidate.incomingStartMs == 90000), isTrue);
  });

  test('chooses a musical candidate instead of only safe crossfade', () {
    final plan = engine.planTransition(
      outgoing: track(id: 'a', energy: 0.65),
      incoming: track(id: 'b', energy: 0.66, section: DjSectionType.intro),
      outgoingPositionMs: 220000,
    );

    expect(plan.candidate.kind, isNot(DjTransitionKind.safeCrossfade));
    expect(plan.steps, isNotEmpty);
    expect(plan.fallback, isFalse);
  });

  test('scores half-time and double-time tempo readings symmetrically', () {
    final fast = track(id: 'fast-128', bpm: 128);
    final halfTime = track(id: 'half-64', bpm: 64);
    final nearTempo = track(id: 'near-120', bpm: 120);

    double tempo(DjTrackProfile outgoing, DjTrackProfile incoming) {
      return engine.brain.generate(
        outgoing: outgoing,
        incoming: incoming,
        outgoingPositionMs: 220000,
      ).firstWhere((candidate) =>
          candidate.kind == DjTransitionKind.safeCrossfade).scores['tempo']!;
    }

    final fastToHalf = tempo(fast, halfTime);
    final halfToFast = tempo(halfTime, fast);
    expect(fastToHalf, 1.0);
    expect(halfToFast, 1.0);
    expect(fastToHalf, halfToFast);
    expect(tempo(fast, nearTempo), greaterThan(0.5));
  });

  test('harmonic mix enables harmonic compatibility scoring', () {
    final outgoing = track(id: 'a', key: 0);
    final incoming = track(id: 'b', key: 0);
    const neutralPolicy = DjPolicy(harmonicMix: false);
    const harmonicPolicy = DjPolicy(harmonicMix: true);

    final neutral = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 220000,
      policy: neutralPolicy,
    );
    final harmonic = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 220000,
      policy: harmonicPolicy,
    );

    final neutralSafe = neutral.firstWhere((c) => c.kind == DjTransitionKind.safeCrossfade);
    final harmonicSafe = harmonic.firstWhere((c) => c.kind == DjTransitionKind.safeCrossfade);

    expect(neutralSafe.scores['harmonic'], 0.5);
    expect(harmonicSafe.scores['harmonic'], 1.0);
    expect(harmonicSafe.score, greaterThan(neutralSafe.score));
  });


  test('Psychic measured loudness, bass and transient metrics influence DJ compatibility', () {
    Map<String, dynamic> psychic({
      required double rms,
      required double bass,
      required double crest,
    }) => {
      'engine': 'Psychic',
      'version': '0.6.1',
      'sufficientData': true,
      'sampledDurationSeconds': 24.0,
      'integratedRmsDb': rms,
      'bassProminenceDb': bass,
      'crestP90Db': crest,
    };

    final outgoing = track(
      id: 'psychic-out',
      psychicAnalysis: psychic(rms: -12, bass: 3, crest: 8),
    );
    final matchedIncoming = track(
      id: 'psychic-match',
      section: DjSectionType.intro,
      psychicAnalysis: psychic(rms: -13, bass: 4, crest: 9),
    );
    final mismatchedIncoming = track(
      id: 'psychic-mismatch',
      section: DjSectionType.intro,
      psychicAnalysis: psychic(rms: -25, bass: -8, crest: 22),
    );

    final matched = engine.brain.generate(
      outgoing: outgoing,
      incoming: matchedIncoming,
      outgoingPositionMs: 220000,
    ).firstWhere((candidate) => candidate.kind == DjTransitionKind.safeCrossfade);
    final mismatched = engine.brain.generate(
      outgoing: outgoing,
      incoming: mismatchedIncoming,
      outgoingPositionMs: 220000,
    ).firstWhere((candidate) => candidate.kind == DjTransitionKind.safeCrossfade);

    expect(matched.scores['psychic'], greaterThan(mismatched.scores['psychic']!));
    expect(matched.score, greaterThan(mismatched.score));
  });

  test('ignores low-confidence section labels for structure scoring and risk', () {
    final outgoing = track(
      id: 'weak-drop-out',
      section: DjSectionType.drop,
      sectionConfidence: 0.40,
    );
    final incoming = track(
      id: 'weak-drop-in',
      section: DjSectionType.drop,
      sectionConfidence: 0.40,
    );
    final candidate = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 220000,
    ).firstWhere((item) => item.kind == DjTransitionKind.safeCrossfade);

    expect(candidate.risks, isNot(contains(DjRiskType.structureCollision)));
    // safeCrossfade applies its 0.60 structure weight to the neutral 0.65 baseline.
    expect(candidate.scores['structure'], closeTo(0.39, 0.0001));
  });

  test('does not trust overlapping section labels at a transition point', () {
    final source = track(id: 'ambiguous-sections');
    final ambiguous = DjTrackProfile(
      songId: source.songId,
      durationMs: source.durationMs,
      beatGrid: source.beatGrid,
      keyRoot: source.keyRoot,
      keyMode: source.keyMode,
      keyConfidence: source.keyConfidence,
      sections: const [
        DjSection(type: DjSectionType.drop, startMs: 210000, endMs: 230000, confidence: 0.9),
        DjSection(type: DjSectionType.outro, startMs: 215000, endMs: 235000, confidence: 0.9),
      ],
      energyCurve: source.energyCurve,
      spectrum: source.spectrum,
      transitions: source.transitions,
      analysisConfidence: source.analysisConfidence,
    );
    final candidate = engine.brain.generate(
      outgoing: ambiguous,
      incoming: track(id: 'clear-intro', section: DjSectionType.intro),
      outgoingPositionMs: 220000,
    ).firstWhere((item) => item.kind == DjTransitionKind.safeCrossfade);

    // The helper's intro section starts at 220s, not the incoming 0s anchor;
    // therefore no section is trusted at the actual entry point (neutral 0.65 × 0.60).
    expect(candidate.scores['structure'], closeTo(0.39, 0.0001));
    expect(candidate.risks, isNot(contains(DjRiskType.structureCollision)));
  });

  test('rewards a trusted incoming pre-chorus that resolves into a drop', () {
    DjTrackProfile incomingWithBuild({required bool includeDrop}) =>
        DjTrackProfile(
          songId: includeDrop ? 'incoming-build-drop' : 'incoming-build-only',
          durationMs: 240000,
          beatGrid: const DjBeatGrid(bpm: 128, confidence: 0.95),
          sections: [
            const DjSection(
              type: DjSectionType.preChorus,
              startMs: 0,
              endMs: 12000,
              confidence: 0.92,
              energy: 0.68,
            ),
            if (includeDrop)
              const DjSection(
                type: DjSectionType.drop,
                startMs: 12000,
                endMs: 42000,
                confidence: 0.94,
                energy: 0.92,
              ),
          ],
          transitions: const DjTransitionMarkers(bestIntroMs: 0),
          analysisConfidence: 0.9,
        );

    DjTransitionCandidate safe(DjTrackProfile incoming) =>
        engine.brain.generate(
          outgoing: track(id: 'trajectory-out', section: DjSectionType.verse),
          incoming: incoming,
          outgoingPositionMs: 220000,
        ).firstWhere((candidate) =>
            candidate.kind == DjTransitionKind.safeCrossfade);

    final progressing = safe(incomingWithBuild(includeDrop: true));
    final unresolved = safe(incomingWithBuild(includeDrop: false));
    expect(progressing.scores['structure'],
        greaterThan(unresolved.scores['structure']!));
  });

  test('avoids cutting a trusted chorus with substantial material remaining', () {
    final chorusOutgoing = track(
      id: 'outgoing-chorus',
      section: DjSectionType.chorus,
    );
    final neutralOutgoing = track(
      id: 'outgoing-neutral',
      section: DjSectionType.verse,
    );
    final incoming = DjTrackProfile(
      songId: 'incoming-no-section-at-entry',
      durationMs: 240000,
      beatGrid: const DjBeatGrid(bpm: 128, confidence: 0.95),
      transitions: const DjTransitionMarkers(bestIntroMs: 0),
      analysisConfidence: 0.9,
    );

    DjTransitionCandidate safe(DjTrackProfile outgoing) =>
        engine.brain.generate(
          outgoing: outgoing,
          incoming: incoming,
          outgoingPositionMs: 220000,
        ).firstWhere((candidate) =>
            candidate.kind == DjTransitionKind.safeCrossfade);

    expect(safe(chorusOutgoing).scores['structure'],
        lessThan(safe(neutralOutgoing).scores['structure']!));
  });

  test('penalizes incoming entry points near confident drops and choruses', () {
    final outgoing = track(id: 'outgoing-risk-test');
    final clearIncoming = track(id: 'clear-incoming', section: DjSectionType.intro);
    final riskyIncoming = track(
      id: 'risky-incoming',
      section: DjSectionType.intro,
      riskyPoints: const [DjTimePoint(4000, confidence: 0.90)],
    );

    DjTransitionCandidate safeCandidate(DjTrackProfile incoming) =>
        engine.brain.generate(
          outgoing: outgoing,
          incoming: incoming,
          outgoingPositionMs: 220000,
        ).firstWhere((candidate) =>
          candidate.kind == DjTransitionKind.safeCrossfade);

    final clear = safeCandidate(clearIncoming);
    final risky = safeCandidate(riskyIncoming);
    expect(risky.risks, contains(DjRiskType.riskyEntry));
    expect(risky.score, lessThan(clear.score));
  });

  DjTrackProfile withMeter(DjTrackProfile source, {
    required List<int> downbeats,
    double downbeatConfidence = 0.9,
    double barConfidence = 0.9,
    double phraseConfidence = 0.9,
    int beatsPerPhrase = 16,
  }) {
    return DjTrackProfile(
      songId: source.songId,
      durationMs: source.durationMs,
      beatGrid: DjBeatGrid(
        bpm: 128,
        confidence: 0.95,
        firstBeatMs: 0,
        beatMs: const [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
        downbeatMs: downbeats,
        downbeatConfidence: downbeatConfidence,
        barConfidence: barConfidence,
        phraseConfidence: phraseConfidence,
        beatsPerPhrase: beatsPerPhrase,
      ),
      keyRoot: source.keyRoot,
      keyMode: source.keyMode,
      keyConfidence: source.keyConfidence,
      sections: source.sections,
      energyCurve: source.energyCurve,
      spectrum: source.spectrum,
      transitions: source.transitions,
      silenceRegions: source.silenceRegions,
      analysisConfidence: source.analysisConfidence,
    );
  }

  test('missing meter evidence stays neutral for beat-level transition scoring', () {
    final outgoing = track(id: 'meter-unknown-out');
    final incoming = track(id: 'meter-unknown-in', section: DjSectionType.intro);
    final candidate = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 220000,
    ).firstWhere((value) => value.kind == DjTransitionKind.safeCrossfade);

    // Phrase score is multiplied by the safe-crossfade phrase weight (0.55).
    expect(candidate.scores['phrase'], closeTo(0.275, 0.0001));
    expect(engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 220000,
    ).any((value) => value.kind == DjTransitionKind.beatBlend), isTrue);
  });

  test('trusted meter evidence rewards aligned bars without penalizing beat fallback', () {
    final outgoing = withMeter(track(id: 'meter-out'), downbeats: const [0, 1875]);
    final alignedIncoming = withMeter(
      track(id: 'meter-aligned', section: DjSectionType.intro),
      downbeats: const [0, 1875],
    );
    final offsetIncoming = withMeter(
      track(id: 'meter-offset', section: DjSectionType.intro),
      downbeats: const [200, 2075],
    );

    DjTransitionCandidate safe(DjTrackProfile incoming) =>
        engine.brain.generate(
          outgoing: outgoing,
          incoming: incoming,
          outgoingPositionMs: 220000,
        ).firstWhere((value) => value.kind == DjTransitionKind.safeCrossfade);

    final aligned = safe(alignedIncoming);
    final offset = safe(offsetIncoming);
    expect(aligned.scores['phrase'], greaterThan(offset.scores['phrase']!));
    expect(engine.brain.generate(
      outgoing: outgoing,
      incoming: alignedIncoming,
      outgoingPositionMs: 220000,
    ).any((value) => value.kind == DjTransitionKind.phraseBlend), isTrue);
  });

  test('requires phrase and bar confidence before proposing phrase blends', () {
    final reliable = track(id: 'reliable');
    final weakPhrase = DjTrackProfile(
      songId: 'weak-phrase',
      durationMs: reliable.durationMs,
      beatGrid: const DjBeatGrid(
        bpm: 128,
        confidence: 0.95,
        firstBeatMs: 0,
        beatMs: [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
        downbeatMs: [0, 1875],
        downbeatConfidence: 0.90,
        barConfidence: 0.90,
        phraseConfidence: 0.35,
      ),
      transitions: const DjTransitionMarkers(bestIntroMs: 0, bestOutroMs: 220000),
      analysisConfidence: 0.9,
    );
    final candidates = engine.brain.generate(
      outgoing: reliable,
      incoming: weakPhrase,
      outgoingPositionMs: 220000,
    );

    expect(candidates.any((c) => c.kind == DjTransitionKind.beatBlend), isTrue);
    expect(candidates.any((c) => c.kind == DjTransitionKind.phraseBlend), isFalse);
  });

  test('phrase boundary stays anchored when the stored beat window starts mid-phrase', () {
    final outgoing = DjTrackProfile(
      songId: 'phrase-window-out',
      durationMs: 240000,
      beatGrid: const DjBeatGrid(
        bpm: 128,
        confidence: 0.95,
        firstBeatMs: 0,
        beatMs: [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
        downbeatMs: [0, 1875, 3750, 5625],
        downbeatConfidence: 0.9,
        barConfidence: 0.9,
        phraseConfidence: 0.9,
      ),
      transitions: const DjTransitionMarkers(bestIntroMs: 0, bestOutroMs: 220000),
      analysisConfidence: 0.9,
    );
    final incoming = DjTrackProfile(
      songId: 'phrase-window-in',
      durationMs: 240000,
      beatGrid: DjBeatGrid(
        bpm: 128,
        confidence: 0.95,
        firstBeatMs: 0,
        // The PCM window begins at beat 7, not at the track's first beat.
        beatMs: List<int>.generate(32, (i) => 3281 + (i * 469)),
        downbeatMs: const [0, 1875, 3750, 5625, 7500, 9375],
        downbeatConfidence: 0.9,
        barConfidence: 0.9,
        phraseConfidence: 0.9,
      ),
      transitions: const DjTransitionMarkers(bestIntroMs: 0, bestOutroMs: 220000),
      analysisConfidence: 0.9,
    );

    final candidates = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 220000,
    );
    final phrase = candidates.firstWhere(
      (candidate) => candidate.kind == DjTransitionKind.phraseBlend,
    );
    expect(phrase.incomingStartMs, 7500);
    // The outgoing deck also lands on its next trusted 16-beat boundary.
    expect(phrase.outgoingStartMs, 225000);
  });

  test('does not phrase-align tracks with incompatible phrase meters', () {
    final outgoing = DjTrackProfile(
      songId: 'meter-16',
      durationMs: 240000,
      beatGrid: const DjBeatGrid(
        bpm: 128, confidence: 0.95, firstBeatMs: 0,
        beatMs: [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
        downbeatMs: [0, 1875], downbeatConfidence: 0.9,
        barConfidence: 0.9, phraseConfidence: 0.9,
        beatsPerPhrase: 16,
      ),
      transitions: const DjTransitionMarkers(bestIntroMs: 0, bestOutroMs: 220000),
      analysisConfidence: 0.9,
    );
    final incoming = DjTrackProfile(
      songId: 'meter-32',
      durationMs: 240000,
      beatGrid: const DjBeatGrid(
        bpm: 128, confidence: 0.95, firstBeatMs: 0,
        beatMs: [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
        downbeatMs: [0, 1875], downbeatConfidence: 0.9,
        barConfidence: 0.9, phraseConfidence: 0.9,
        beatsPerPhrase: 32,
      ),
      transitions: const DjTransitionMarkers(bestIntroMs: 0, bestOutroMs: 220000),
      analysisConfidence: 0.9,
    );
    final candidates = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 220000,
    );

    expect(candidates.any((c) => c.kind == DjTransitionKind.beatBlend), isTrue);
    expect(candidates.any((c) => c.kind == DjTransitionKind.phraseBlend), isFalse);
  });

  test('does not label a one-sided alignment as a phrase blend', () {
    DjTrackProfile phraseTrack({
      required String id,
      required int outroMs,
    }) => DjTrackProfile(
      songId: id,
      durationMs: 240000,
      beatGrid: const DjBeatGrid(
        bpm: 128,
        confidence: 0.95,
        firstBeatMs: 0,
        beatMs: [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
        downbeatMs: [0, 1875],
        downbeatConfidence: 0.9,
        barConfidence: 0.9,
        phraseConfidence: 0.9,
        beatsPerPhrase: 32,
      ),
      transitions: DjTransitionMarkers(
        bestIntroMs: 0,
        bestOutroMs: outroMs,
      ),
      analysisConfidence: 0.9,
    );

    final outgoing = phraseTrack(id: 'long-phrase-out', outroMs: 211000);
    final incoming = phraseTrack(id: 'long-phrase-in', outroMs: 220000);
    final candidates = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 200000,
    );

    // The next outgoing 32-beat phrase boundary is 225s, fourteen
    // seconds after the selected 211s mix-out cue: too far to defer to.
    expect(candidates.any((c) => c.kind == DjTransitionKind.phraseBlend), isFalse);
    expect(candidates.any((c) => c.kind == DjTransitionKind.beatBlend), isTrue);
    expect(candidates.any((c) => c.kind == DjTransitionKind.safeCrossfade), isTrue);
  });

  test('plans repeat-one from a safe outro cue into the same track intro', () {
    final self = track(id: 'repeat-self', section: DjSectionType.outro);
    final candidates = engine.brain.generate(
      outgoing: self,
      incoming: self,
      outgoingPositionMs: 200000,
      preferredDurationMs: 6500,
      maxDurationMs: 12000,
    );

    expect(candidates, isNotEmpty);
    expect(candidates.first.outgoingStartMs, 220000);
    expect(candidates.first.incomingStartMs, 0);
    expect(candidates.first.durationMs, greaterThanOrEqualTo(2000));
  });

  test('honours manually saved Mix-Out and Mix-In cue markers', () {
    final outgoing = track(id: 'manual-out');
    final incoming = track(id: 'manual-in');
    final editedOutgoing = DjTrackProfile(
      songId: outgoing.songId,
      durationMs: outgoing.durationMs,
      beatGrid: outgoing.beatGrid,
      keyRoot: outgoing.keyRoot,
      keyMode: outgoing.keyMode,
      keyConfidence: outgoing.keyConfidence,
      sections: outgoing.sections,
      energyCurve: outgoing.energyCurve,
      spectrum: outgoing.spectrum,
      transitions: const DjTransitionMarkers(
        bestOutroMs: 190000,
        safeMixOuts: [DjTimePoint(190000, confidence: 1)],
      ),
      analysisConfidence: outgoing.analysisConfidence,
    );
    final editedIncoming = DjTrackProfile(
      songId: incoming.songId,
      durationMs: incoming.durationMs,
      beatGrid: incoming.beatGrid,
      keyRoot: incoming.keyRoot,
      keyMode: incoming.keyMode,
      keyConfidence: incoming.keyConfidence,
      sections: incoming.sections,
      energyCurve: incoming.energyCurve,
      spectrum: incoming.spectrum,
      transitions: const DjTransitionMarkers(
        bestIntroMs: 10000,
        safeMixIns: [DjTimePoint(10000, confidence: 1)],
      ),
      analysisConfidence: incoming.analysisConfidence,
    );

    final candidates = engine.brain.generate(
      outgoing: editedOutgoing,
      incoming: editedIncoming,
      outgoingPositionMs: 0,
      preferredDurationMs: 6500,
      maxDurationMs: 15000,
    );
    final safe = candidates.firstWhere(
      (candidate) => candidate.kind == DjTransitionKind.safeCrossfade,
    );
    expect(safe.outgoingStartMs, 190000);
    expect(safe.incomingStartMs, 10000);
  });

  test('ignores low-confidence saved mix cues and uses trusted anchors', () {
    final outgoing = DjTrackProfile(
      songId: 'cue-out',
      durationMs: 240000,
      beatGrid: const DjBeatGrid(bpm: 128, confidence: 0.95),
      transitions: const DjTransitionMarkers(
        bestOutroMs: 220000,
        safeMixOuts: [
          DjTimePoint(205000, confidence: 0.40),
          DjTimePoint(218000, confidence: 0.82),
        ],
      ),
      analysisConfidence: 0.9,
    );
    final incoming = DjTrackProfile(
      songId: 'cue-in',
      durationMs: 240000,
      beatGrid: const DjBeatGrid(bpm: 128, confidence: 0.95),
      transitions: const DjTransitionMarkers(
        bestIntroMs: 6000,
        safeMixIns: [
          DjTimePoint(12000, confidence: 0.35),
          DjTimePoint(4000, confidence: 0.80),
        ],
      ),
      analysisConfidence: 0.9,
    );

    final safe = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 200000,
    ).firstWhere((candidate) =>
        candidate.kind == DjTransitionKind.safeCrossfade);

    expect(safe.outgoingStartMs, 218000);
    expect(safe.incomingStartMs, 4000);
  });

  test('keeps a usable fallback when analysis is absent', () {
    const unknown = DjTrackProfile(songId: 'unknown');
    final plan = engine.planTransition(
      outgoing: unknown,
      incoming: unknown,
      outgoingPositionMs: 0,
    );

    expect(plan.candidate.kind, DjTransitionKind.safeCrossfade);
    expect(plan.steps, isNotEmpty);
  });
  test('prefers beat-aligned incoming anchors', () {
    final incoming = track(id: 'b', section: DjSectionType.intro);
    final plan = engine.planTransition(
      outgoing: track(id: 'a'),
      incoming: incoming,
      outgoingPositionMs: 220000,
    );
    expect(const <int>[0, 469, 938, 1406, 1875, 2344, 2813, 3281].contains(plan.candidate.incomingStartMs), isTrue);
  });

  test('rewards a high-confidence near-end PCM silence anchor', () {
    final incoming = track(id: 'b', section: DjSectionType.intro);
    final withoutSilence = engine.brain.generate(
      outgoing: track(id: 'a'),
      incoming: incoming,
      outgoingPositionMs: 220000,
    ).firstWhere((candidate) => candidate.kind == DjTransitionKind.safeCrossfade);
    final withSilence = engine.brain.generate(
      outgoing: track(
        id: 'a',
        silenceRegions: const [
          DjSilenceRegion(
            startMs: 218000,
            endMs: 232000,
            minimumDbfs: -58,
            confidence: 0.92,
          ),
        ],
      ),
      incoming: incoming,
      outgoingPositionMs: 220000,
    ).firstWhere((candidate) => candidate.kind == DjTransitionKind.safeCrossfade);

    expect(withSilence.scores['silence'], greaterThan(0.9));
    expect(withSilence.score, greaterThan(withoutSilence.score));
  });

  test('ignores weak silence and quiet mid-track breakdown evidence', () {
    final incoming = track(id: 'b', section: DjSectionType.intro);
    final weak = track(
      id: 'weak',
      silenceRegions: const [
        DjSilenceRegion(
          startMs: 218000,
          endMs: 232000,
          minimumDbfs: -58,
          confidence: 0.62,
        ),
      ],
    );
    final breakdown = track(
      id: 'breakdown',
      silenceRegions: const [
        DjSilenceRegion(
          startMs: 120000,
          endMs: 132000,
          minimumDbfs: -58,
          confidence: 0.96,
        ),
      ],
    );
    for (final outgoing in [weak, breakdown]) {
      final candidate = engine.brain.generate(
        outgoing: outgoing,
        incoming: incoming,
        outgoingPositionMs: 220000,
      ).firstWhere((value) => value.kind == DjTransitionKind.safeCrossfade);
      expect(candidate.scores['silence'], 0.5);
    }
  });

  test('evaluates outgoing risks at the selected transition anchor', () {
    final outgoing = track(
      id: 'a',
      energy: 0.8,
      energyCurve: const [
        DjEnergyPoint(timeMs: 200000, value: 0.1),
        DjEnergyPoint(timeMs: 220000, value: 0.8),
      ],
    );
    final incoming = track(
      id: 'b',
      energy: 0.8,
      section: DjSectionType.intro,
    );

    final candidate = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 200000,
    ).firstWhere((value) => value.kind == DjTransitionKind.safeCrossfade);

    expect(candidate.outgoingStartMs, 220000);
    // The outgoing deck has local evidence at the selected anchor, but the
    // incoming deck has no sampled energy curve. Its energy must remain neutral
    // rather than borrowing the profile-wide fallback value as measured data.
    expect(candidate.scores['energy'], closeTo(0.705, 0.001));
    expect(candidate.risks, isNot(contains(DjRiskType.energyShock)));
  });

  test('distant energy samples cannot mislead transition trajectory scoring', () {
    final outgoing = track(
      id: 'stale-energy-out',
      energyCurve: const [
        DjEnergyPoint(timeMs: 0, value: 0.0, slope: -0.5),
        DjEnergyPoint(timeMs: 10000, value: 0.0, slope: -0.5),
      ],
    );
    final incoming = track(
      id: 'stale-energy-in',
      section: DjSectionType.intro,
      energyCurve: const [
        DjEnergyPoint(timeMs: 100000, value: 1.0, slope: 0.5),
        DjEnergyPoint(timeMs: 120000, value: 1.0, slope: 0.5),
      ],
    );

    final candidate = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 200000,
    ).firstWhere((value) => value.kind == DjTransitionKind.safeCrossfade);

    // Both anchors are outside the 30-second evidence window. Missing local
    // evidence is neutral rather than borrowing unrelated track sections.
    expect(candidate.scores['energy'], closeTo(0.9, 0.0001));
  });

  test('caps blend duration to both decks remaining playable material', () {
    final shortOutgoing = DjTrackProfile(
      songId: 'out',
      durationMs: 225000,
      beatGrid: const DjBeatGrid(bpm: 128, confidence: 0.95),
      transitions: const DjTransitionMarkers(bestOutroMs: 220000),
      analysisConfidence: 0.9,
    );
    final shortIncoming = DjTrackProfile(
      songId: 'in',
      durationMs: 4000,
      beatGrid: const DjBeatGrid(bpm: 128, confidence: 0.95),
      analysisConfidence: 0.9,
    );
    final candidates = engine.brain.generate(
      outgoing: shortOutgoing,
      incoming: shortIncoming,
      outgoingPositionMs: 200000,
      preferredDurationMs: 12000,
      maxDurationMs: 16000,
    );

    expect(candidates, isNotEmpty);
    expect(candidates.every((candidate) =>
        candidate.outgoingStartMs == 220000 &&
        candidate.durationMs >= 2000 &&
        candidate.durationMs <= 4000), isTrue);
  });

  test('does not create a blend when either deck has less than two seconds left', () {
    final outgoing = DjTrackProfile(
      songId: 'out',
      durationMs: 221000,
      beatGrid: const DjBeatGrid(bpm: 128, confidence: 0.95),
      transitions: const DjTransitionMarkers(bestOutroMs: 220000),
      analysisConfidence: 0.9,
    );
    final incoming = track(id: 'in', section: DjSectionType.intro);
    final candidates = engine.brain.generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 200000,
    );

    expect(candidates, isEmpty);
  });

  test('uses energy slope when ranking candidates', () {
    final outgoing = track(id: 'a', energy: 0.7);
    final incoming = DjTrackProfile(
      songId: 'b',
      durationMs: 240000,
      beatGrid: const DjBeatGrid(
        bpm: 128,
        confidence: 0.95,
        firstBeatMs: 0,
        beatMs: [0, 469, 938, 1406, 1875, 2344, 2813, 3281],
        downbeatMs: [0, 1875],
        downbeatConfidence: 0.85,
        barConfidence: 0.85,
        phraseConfidence: 0.8,
      ),
      keyRoot: 0,
      keyMode: 'minor',
      keyConfidence: 0.9,
      sections: const [DjSection(type: DjSectionType.intro, startMs: 0, endMs: 20000, confidence: 0.9)],
      energyCurve: const [
        DjEnergyPoint(timeMs: 0, value: 0.5, slope: 0.5),
        DjEnergyPoint(timeMs: 10000, value: 0.7, slope: 0.5),
      ],
      spectrum: const DjSpectralProfile(bassDensity: 0.65, centroid: 0.5, spectralFlux: 0.5, confidence: 0.9),
      transitions: const DjTransitionMarkers(bestIntroMs: 0, bestOutroMs: 220000),
      analysisConfidence: 0.9,
    );
    final plan = engine.planTransition(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: 220000,
    );
    expect(plan.candidate.score, greaterThan(0.0));
  });


  test('keeps fallback non-executable for a negative outgoing position', () {
    const unknown = DjTrackProfile(songId: 'unknown');
    final plan = engine.planTransition(
      outgoing: unknown,
      incoming: unknown,
      outgoingPositionMs: -1,
    );

    expect(plan.fallback, isTrue);
    expect(plan.reason, 'insufficient_playable_duration');
    expect(plan.candidate.durationMs, 0);
    expect(plan.steps, isEmpty);
  });

  test('normalizes a requested maximum below the minimum blend duration', () {
    final candidates = engine.brain.generate(
      outgoing: track(id: 'out'),
      incoming: track(id: 'in', section: DjSectionType.intro),
      outgoingPositionMs: 220000,
      preferredDurationMs: 8000,
      maxDurationMs: 1000,
    );

    expect(candidates, isNotEmpty);
    expect(candidates.every((candidate) => candidate.durationMs == 2000), isTrue);
  });

}
