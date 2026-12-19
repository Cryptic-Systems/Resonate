import '../core/dj_types.dart';
import '../core/dj_policy.dart';
import '../core/dj_incoming_entry_policy.dart';
import '../core/dj_silence_transition_policy.dart';

class DjTransitionBrain {
  const DjTransitionBrain();

  DjTransitionCandidate choose({
    required DjTrackProfile outgoing,
    required DjTrackProfile incoming,
    required int outgoingPositionMs,
    int preferredDurationMs = 8000,
    int maxDurationMs = 1 << 30,
    DjPolicy policy = DjPolicy.balanced,
    bool allowReviewedLateCue = false,
  }) {
    // Do not invent an "intelligent" transition when profiles are too weak
    // for the active policy floor. Playback continues through the safe path.
    final floor = policy.analysisFloor;
    if (outgoing.analysisConfidence < floor && incoming.analysisConfidence < floor) {
      return _fallback(incoming, preferredDurationMs, outgoing: outgoing, outgoingPositionMs: outgoingPositionMs, maxDurationMs: maxDurationMs, allowReviewedLateCue: allowReviewedLateCue);
    }

    final candidates = generate(
      outgoing: outgoing,
      incoming: incoming,
      outgoingPositionMs: outgoingPositionMs,
      preferredDurationMs: preferredDurationMs,
      maxDurationMs: maxDurationMs,
      policy: policy,
      allowReviewedLateCue: allowReviewedLateCue,
    );
    if (candidates.isEmpty) return _fallback(incoming, preferredDurationMs, outgoing: outgoing, outgoingPositionMs: outgoingPositionMs, maxDurationMs: maxDurationMs, allowReviewedLateCue: allowReviewedLateCue);
    final sorted = [...candidates]..sort((a, b) => b.score.compareTo(a.score));
    final best = sorted.first;
    if (!policy.acceptsCandidate(best)) {
      return _fallback(incoming, preferredDurationMs, outgoing: outgoing, outgoingPositionMs: outgoingPositionMs, maxDurationMs: maxDurationMs, allowReviewedLateCue: allowReviewedLateCue);
    }
    return best;
  }

  List<DjTransitionCandidate> generate({
    required DjTrackProfile outgoing,
    required DjTrackProfile incoming,
    DjPolicy policy = DjPolicy.balanced,
    required int outgoingPositionMs,
    int preferredDurationMs = 8000,
    int maxDurationMs = 1 << 30,
    bool allowReviewedLateCue = false,
  }) {
    final result = <DjTransitionCandidate>[];
    final outgoingAnchor = _bestOutgoingAnchor(outgoing, outgoingPositionMs);
    // Keep the public API safe when callers provide a ceiling below the
    // minimum executable blend duration.
    final effectiveMaxDurationMs = maxDurationMs < 2000 ? 2000 : maxDurationMs;
    final baseDuration = preferredDurationMs.clamp(2000, effectiveMaxDurationMs).toInt();

    void add(DjTransitionKind kind, int inMs, int duration, Map<String, double> scores, {int? outMs}) {
      final selectedOutMs = outMs ?? outgoingAnchor;
      // A blend must fit entirely inside the remaining playable material on
      // both decks. Unknown durations remain unconstrained rather than guessed.
      if (selectedOutMs < 0 || inMs < 0 ||
          (!allowReviewedLateCue &&
              !DjIncomingEntryPolicy.isAutomaticOpeningEntry(inMs, incoming.durationMs))) return;
      final outgoingAvailable = outgoing.durationMs == null
          ? null
          : outgoing.durationMs! - selectedOutMs;
      final incomingAvailable = incoming.durationMs == null
          ? null
          : incoming.durationMs! - inMs;
      if ((outgoingAvailable != null && outgoingAvailable < 2000) ||
          (incomingAvailable != null && incomingAvailable < 2000)) {
        return;
      }
      var durationLimit = effectiveMaxDurationMs;
      if (outgoingAvailable != null && outgoingAvailable < durationLimit) {
        durationLimit = outgoingAvailable;
      }
      if (incomingAvailable != null && incomingAvailable < durationLimit) {
        durationLimit = incomingAvailable;
      }
      if (durationLimit < 2000) return;
      final boundedDuration = duration.clamp(2000, durationLimit).toInt();
      final risk = _risks(outgoing, incoming, selectedOutMs, inMs);
      final confidence = _confidence(outgoing, incoming, scores);
      final score = (_weightedScore(scores, policy: policy)
              - _riskPenalty(risk) * policy.riskPenaltyScale
              + policy.kindBias(kind))
          .clamp(0.0, 1.0)
          .toDouble();
      result.add(DjTransitionCandidate(
        kind: kind,
        outgoingStartMs: selectedOutMs,
        incomingStartMs: inMs,
        durationMs: boundedDuration,
        score: score,
        confidence: confidence,
        scores: scores,
        risks: risk,
      ));
    }

    final intro = _bestIncomingAnchor(incoming, allowReviewedLateCue: allowReviewedLateCue);
    final out = outgoing.transitions.bestOutroMs;
    if (out != null && (outgoing.durationMs == null || outgoing.durationMs! - outgoingAnchor > 2500)) {
      add(
        DjTransitionKind.outroIntro,
        intro,
        _musicalBlendDurationMs(DjTransitionKind.outroIntro, outgoing, incoming, baseDuration, effectiveMaxDurationMs),
        _scorePair(outgoing, incoming, outgoingAnchor, intro, 0.92, 0.90, policy: policy),
      );
    }

    if (outgoing.beatGrid.usable && incoming.beatGrid.usable) {
      final aligned = _nextBeat(incoming, intro);
      add(
        DjTransitionKind.beatBlend,
        aligned,
        _musicalBlendDurationMs(DjTransitionKind.beatBlend, outgoing, incoming, baseDuration, effectiveMaxDurationMs),
        _scorePair(outgoing, incoming, outgoingAnchor, aligned, 0.80, 0.78, policy: policy),
      );

      // Phrase boundaries are a stronger claim than beat alignment. Only
      // propose them when both grids carry independent phrase/bar evidence
      // and agree on meter; otherwise retain the safer beat-level candidate.
      if (_phraseGridTrusted(outgoing.beatGrid) &&
          _phraseGridTrusted(incoming.beatGrid) &&
          outgoing.beatGrid.beatsPerPhrase == incoming.beatGrid.beatsPerPhrase) {
        final phrase = _nextPhrase(incoming, aligned);
        final outgoingPhrase = _nextPhrase(outgoing, outgoingAnchor);
        // Keep the selected safe/manual mix-out as the baseline. A phrase
        // boundary may refine it only when it is close enough to avoid
        // delaying the handoff past the intended outro or saved cue.
        final outgoingPhraseIsNearAnchor =
            outgoingPhrase >= outgoingAnchor &&
            // Phrase alignment may refine the selected cue, but must not
            // postpone a planned mix-out by more than the established
            // eight-second cue tolerance. This is a cue-deferral guard,
            // not a limit on the blend's performance duration.
            outgoingPhrase - outgoingAnchor <= 8000;
        // A phrase blend must land both decks on compatible phrase
        // boundaries. If the outgoing boundary is too far from its selected
        // mix-out cue, keep the beat/safe candidates instead of labelling a
        // one-sided alignment as a phrase blend.
        if (outgoingPhraseIsNearAnchor) {
          add(
            DjTransitionKind.phraseBlend,
            phrase,
            _musicalBlendDurationMs(DjTransitionKind.phraseBlend, outgoing, incoming, baseDuration, effectiveMaxDurationMs),
            _scorePair(outgoing, incoming, outgoingPhrase, phrase, 0.92, 0.88, policy: policy),
            outMs: outgoingPhrase,
          );
        }
      }
    }

    final breakdown = _findSection(incoming, DjSectionType.breakdown);
    final drop = _findSection(incoming, DjSectionType.drop);
    if (breakdown != null && drop != null && drop.startMs > breakdown.startMs) {
      add(
        DjTransitionKind.breakdownDrop,
        breakdown.startMs,
        (drop.startMs - breakdown.startMs).clamp(2000, effectiveMaxDurationMs).toInt(),
        _scorePair(outgoing, incoming, outgoingAnchor, breakdown.startMs, 0.88, 0.95, policy: policy),
      );
    }

    add(
      DjTransitionKind.energyBridge,
      intro,
      _musicalBlendDurationMs(DjTransitionKind.energyBridge, outgoing, incoming, baseDuration, effectiveMaxDurationMs),
      _scorePair(outgoing, incoming, outgoingAnchor, intro, 0.72, 0.72, policy: policy),
    );

    add(
      DjTransitionKind.safeCrossfade,
      intro,
      baseDuration,
      _scorePair(outgoing, incoming, outgoingAnchor, intro, 0.55, 0.60, policy: policy),
    );

    return result;
  }

  int? _trustedPhraseDurationMs(DjBeatGrid grid) {
    final bpm = grid.bpm;
    if (!grid.usable ||
        bpm == null ||
        !bpm.isFinite ||
        grid.beatsPerPhrase < 4 ||
        grid.beatsPerPhrase > 64 ||
        !grid.phraseConfidence.isFinite ||
        grid.phraseConfidence < 0.60) {
      return null;
    }
    final duration = (60000.0 / bpm) * grid.beatsPerPhrase;
    if (!duration.isFinite || duration <= 0 || duration > 1 << 30) return null;
    return duration.round();
  }

  /// Let the blend occupy complete musical phrases when the grids support it.
  /// The only upper bound is the caller's explicit limit or playable material
  /// on either deck; PCM cache page size is deliberately not involved.
  int _musicalBlendDurationMs(
    DjTransitionKind kind,
    DjTrackProfile outgoing,
    DjTrackProfile incoming,
    int fallbackMs,
    int maxDurationMs,
  ) {
    final phraseDurations = [
      _trustedPhraseDurationMs(outgoing.beatGrid),
      _trustedPhraseDurationMs(incoming.beatGrid),
    ].whereType<int>().toList(growable: false);
    if (phraseDurations.isEmpty) {
      return fallbackMs.clamp(2000, maxDurationMs).toInt();
    }
    final phraseMs = phraseDurations.length == 2
        ? ((phraseDurations[0] + phraseDurations[1]) / 2).round()
        : phraseDurations.single;
    final phraseCount = switch (kind) {
      DjTransitionKind.phraseBlend || DjTransitionKind.energyBridge => 2,
      DjTransitionKind.beatBlend || DjTransitionKind.outroIntro => 1,
      DjTransitionKind.breakdownDrop || DjTransitionKind.safeCrossfade => 0,
    };
    if (phraseCount == 0) {
      return fallbackMs.clamp(2000, maxDurationMs).toInt();
    }
    final requested = phraseMs * phraseCount;
    return requested.clamp(2000, maxDurationMs).toInt();
  }

  bool _phraseGridTrusted(DjBeatGrid grid) {
    if (!grid.usable || grid.phraseConfidence < 0.60) return false;
    if (grid.downbeatMs.isNotEmpty) return grid.downbeatConfidence >= 0.55;
    return grid.barConfidence >= 0.60;
  }

  Map<String, double> _scorePair(
    DjTrackProfile a, DjTrackProfile b, int outPos, int inPos,
    double phraseWeight, double structureWeight, {
    DjPolicy policy = DjPolicy.balanced,
  }) {
    final tempo = _tempoScore(a, b);
    final harmonic = policy.harmonicMix ? _harmonicScore(a, b) : 0.5;
    final energy = _energyTrajectoryScore(a, b, outPos, inPos);
    final spectrum = _spectrumScore(a, b);
    final phrase = _phraseScore(a, b, inPos);
    final structure = _structureScore(a, b, outPos, inPos);
    final silence = _outgoingSilenceScore(a, outPos);
    final psychic = _psychicPairScore(a, b);
    final scores = <String, double>{
      'tempo': tempo,
      'harmonic': harmonic,
      'energy': energy.clamp(0.0, 1.0).toDouble(),
      'spectrum': spectrum,
      'phrase': (phrase * phraseWeight).clamp(0.0, 1.0).toDouble(),
      'structure': (structure * structureWeight).clamp(0.0, 1.0).toDouble(),
      'silence': silence,
      'confidence': _analysisConfidence(a, b),
    };
    if (psychic != null) scores['psychic'] = psychic;
    return scores;
  }

  /// Compares measured Psychic loudness, bass prominence and transient shape.
  /// Missing/low-confidence reports remain neutral and never penalize a track.
  double? _psychicPairScore(DjTrackProfile a, DjTrackProfile b) {
    Map<String, dynamic>? usable(DjTrackProfile profile) {
      final report = profile.psychicAnalysis;
      if (report == null || report['sufficientData'] != true) return null;
      final duration = report['sampledDurationSeconds'];
      if (duration is! num || !duration.isFinite || duration < 8.0) return null;
      return report;
    }

    final x = usable(a);
    final y = usable(b);
    if (x == null || y == null) return null;

    double? metric(Map<String, dynamic> report, String key) {
      final value = report[key];
      return value is num && value.isFinite ? value.toDouble() : null;
    }

    final loudnessA = metric(x, 'integratedRmsDb');
    final loudnessB = metric(y, 'integratedRmsDb');
    final bassA = metric(x, 'bassProminenceDb');
    final bassB = metric(y, 'bassProminenceDb');
    final crestA = metric(x, 'crestP90Db');
    final crestB = metric(y, 'crestP90Db');
    if ([loudnessA, loudnessB, bassA, bassB, crestA, crestB].any((v) => v == null)) {
      return null;
    }

    final loudnessMatch = (1.0 - (loudnessA! - loudnessB!).abs() / 12.0)
        .clamp(0.0, 1.0).toDouble();
    final bassMatch = (1.0 - (bassA! - bassB!).abs() / 10.0)
        .clamp(0.0, 1.0).toDouble();
    final transientMatch = (1.0 - (crestA! - crestB!).abs() / 12.0)
        .clamp(0.0, 1.0).toDouble();
    return loudnessMatch * 0.40 + bassMatch * 0.35 + transientMatch * 0.25;
  }

  double _weightedScore(Map<String, double> s, {DjPolicy policy = DjPolicy.balanced}) {
    final phraseBoost = policy.phraseWeightBoost;
    final psychic = s['psychic'];
    if (psychic == null || psychic < 0) {
      // Preserve the established recommendation weights until both tracks
      // have a sufficiently sampled Psychic report.
      return (s['tempo'] ?? 0.5) * 0.22 +
          (s['harmonic'] ?? 0.5) * 0.18 +
          (s['energy'] ?? 0.5) * 0.14 +
          (s['spectrum'] ?? 0.5) * 0.09 +
          (s['phrase'] ?? 0.5) * (0.14 + phraseBoost) +
          (s['structure'] ?? 0.5) * 0.10 +
          (s['silence'] ?? 0.5) * 0.06 +
          (s['confidence'] ?? 0.5) * 0.07;
    }
    return (s['tempo'] ?? 0.5) * 0.20 +
        (s['harmonic'] ?? 0.5) * 0.16 +
        (s['energy'] ?? 0.5) * 0.12 +
        (s['spectrum'] ?? 0.5) * 0.07 +
        (s['phrase'] ?? 0.5) * (0.14 + phraseBoost) +
        (s['structure'] ?? 0.5) * 0.10 +
        (s['silence'] ?? 0.5) * 0.06 +
        (s['confidence'] ?? 0.5) * 0.07 +
        psychic * 0.08;
  }


  double _tempoScore(DjTrackProfile a, DjTrackProfile b) {
    final x = a.beatGrid.bpm, y = b.beatGrid.bpm;
    if (x == null || y == null || !x.isFinite || !y.isFinite || x <= 0 || y <= 0) {
      return 0.5;
    }

    // Compare the faster/slower ratio so half-time and double-time readings
    // are treated symmetrically. A 64 BPM halftime grid and a 128 BPM grid
    // describe the same pulse relationship; the previous directional formula
    // handled 128→64 differently from 64→128 and understated valid matches.
    final ratio = x > y ? x / y : y / x;
    final directDistance = ratio - 1.0;
    final halfDoubleDistance = (ratio - 2.0).abs() / 2.0;
    final distance = directDistance < halfDoubleDistance ? directDistance : halfDoubleDistance;
    return (1 - distance / 0.20).clamp(0.0, 1.0).toDouble();
  }

  double _harmonicScore(DjTrackProfile a, DjTrackProfile b) {
    if (!a.hasKey || !b.hasKey) return 0.5;
    final rootDistance = (a.keyRoot! - b.keyRoot!).abs();
    final chromatic = rootDistance > 6 ? 12 - rootDistance : rootDistance;
    final mode = a.keyMode == b.keyMode;
    if (chromatic == 0 && mode) return 1.0;
    if (chromatic == 0) return 0.88;
    if (chromatic == 1 && mode) return 0.78;
    if (chromatic == 2 && mode) return 0.58;
    return (0.46 - chromatic * 0.035).clamp(0.12, 0.5).toDouble();
  }

  double _spectrumScore(DjTrackProfile a, DjTrackProfile b) {
    final x = a.spectrum, y = b.spectrum;
    final bass = 1 - (x.bassDensity - y.bassDensity).abs();
    final centroid = 1 - (x.centroid - y.centroid).abs();
    final flux = 1 - (x.spectralFlux - y.spectralFlux).abs();
    return (bass * 0.45 + centroid * 0.30 + flux * 0.25).clamp(0.0, 1.0).toDouble();
  }

  double _phraseScore(DjTrackProfile a, DjTrackProfile b, int inPos) {
    // Phrase alignment is only meaningful when both decks have independent
    // bar/phrase evidence. Missing meter evidence must remain neutral for
    // beat-level and ordinary crossfade candidates, not become a penalty.
    if (!_phraseGridTrusted(a.beatGrid) ||
        !_phraseGridTrusted(b.beatGrid) ||
        a.beatGrid.beatsPerPhrase != b.beatGrid.beatsPerPhrase) {
      return 0.5;
    }

    final bar = b.beatGrid.downbeatMs.isEmpty
        ? b.beatGrid.barConfidence
        : _distanceToAny(inPos, b.beatGrid.downbeatMs) <= 140
            ? b.beatGrid.downbeatConfidence
            : 0.45;
    final phrase = b.beatGrid.phraseConfidence;
    return ((bar * 0.40) + (phrase * 0.40) + 0.20)
        .clamp(0.0, 1.0).toDouble();
  }

  // PCM energy is sampled in short, separated windows. Do not extrapolate a
  // value or trend across the unanalysed gaps between those windows.
  static const int _maximumLocalEnergyEvidenceDistanceMs =
      DjTrackProfile.maximumEnergyEvidenceDistanceMs;

  double _energyTrajectoryScore(DjTrackProfile a, DjTrackProfile b, int outPos, int inPos) {
    final outEnergy = a.energyAt(outPos);
    final inEnergy = b.energyAt(inPos);
    final level = 1 - (outEnergy - inEnergy).abs();
    final outSlope = _slopeAt(a, outPos);
    final inSlope = _slopeAt(b, inPos);
    final direction = ((-outSlope * inSlope) > 0 ? 0.78 : 1.0);
    final choreography = (0.5 + (inSlope - outSlope).clamp(-0.5, 0.5)).clamp(0.0, 1.0);
    return (level * 0.65 + choreography * 0.20 + direction * 0.15)
        .clamp(0.0, 1.0).toDouble();
  }

  double _slopeAt(DjTrackProfile p, int ms) {
    DjEnergyPoint? best;
    var distance = _maximumLocalEnergyEvidenceDistanceMs + 1;
    for (final point in p.energyCurve) {
      if (point.timeMs < 0 || !point.slope.isFinite) continue;
      final candidateDistance = (point.timeMs - ms).abs();
      if (candidateDistance < distance) {
        best = point;
        distance = candidateDistance;
      }
    }
    return best?.slope.clamp(-0.5, 0.5).toDouble() ?? 0;
  }

  double _distanceToAny(int target, List<int> points) {
    var best = 1 << 30;
    for (final point in points) {
      final d = (point - target).abs();
      if (d < best) best = d;
      if (point > target + best) break;
    }
    return best.toDouble();
  }

  bool _isTrustedTransitionCue(DjTimePoint point) =>
      point.timeMs >= 0 &&
      point.confidence.isFinite &&
      point.confidence >= 0.65;

  int _bestOutgoingAnchor(DjTrackProfile profile, int currentMs) {
    // A trusted, sustained tail-silence region takes precedence over generic
    // outro markers. It is selected only when it is still ahead of playback,
    // within the planner look-ahead, and close to the actual track tail.
    final silenceCue = DjSilenceTransitionPolicy.nextSafeTailCue(
      profile: profile,
      currentPositionMs: currentMs,
    );
    if (silenceCue != null) return silenceCue;

    final candidates = profile.transitions.safeMixOuts
        .where(_isTrustedTransitionCue)
        .map((point) => point.timeMs)
        .where((ms) => ms >= currentMs &&
            (profile.durationMs == null || ms < profile.durationMs!))
        .toList();
    final outro = profile.transitions.bestOutroMs;
    if (outro != null && outro >= currentMs) candidates.add(outro);
    if (candidates.isEmpty) return currentMs;
    candidates.sort();
    return candidates.first;
  }

  int _bestIncomingAnchor(DjTrackProfile profile, {bool allowReviewedLateCue = false}) {
    final candidates = <int>[
      ...profile.transitions.safeMixIns
          .where(_isTrustedTransitionCue)
          .map((point) => point.timeMs),
      if (profile.transitions.bestIntroMs != null) profile.transitions.bestIntroMs!,
    ];
    final eligible = allowReviewedLateCue
        ? candidates.where((value) => value >= 0).toList()
        : candidates.where((value) => DjIncomingEntryPolicy.isAutomaticOpeningEntry(value, profile.durationMs)).toList();
    if (eligible.isEmpty) return 0;
    eligible.sort();
    return eligible.first;
  }

  /// Rewards a transition anchor that is close to confidently measured,
  /// near-end PCM silence. Quiet musical sections are not treated as silence:
  /// evidence must be deep, sustained, late in the track, and close to anchor.
  /// Missing or weak evidence remains neutral.
  double _outgoingSilenceScore(DjTrackProfile profile, int anchorMs) {
    final duration = profile.durationMs;
    if (duration == null || duration <= 0 || profile.silenceRegions.isEmpty) {
      return 0.5;
    }
    var best = 0.5;
    for (final region in profile.silenceRegions) {
      if (!_isTrustedLateSilence(profile, region)) continue;
      final distance = _silenceDistance(anchorMs, region.startMs, region.endMs);
      if (distance > 12000) continue;
      final proximity = (1.0 - distance / 12000.0).clamp(0.0, 1.0);
      final score = 0.5 + 0.5 * proximity * region.confidence;
      if (score > best) best = score;
    }
    return best;
  }

  bool _hasTrustedSilenceNear(DjTrackProfile profile, int anchorMs) {
    return profile.silenceRegions.any((region) =>
        _isTrustedLateSilence(profile, region) &&
        _silenceDistance(anchorMs, region.startMs, region.endMs) <= 12000);
  }

  bool _isTrustedLateSilence(DjTrackProfile profile, DjSilenceRegion region) {
    final duration = profile.durationMs;
    return duration != null &&
        duration > 0 &&
        region.confidence >= 0.78 &&
        region.durationMs >= 2000 &&
        region.minimumDbfs <= -48.0 &&
        region.startMs >= duration * 0.75 &&
        region.endMs >= duration * 0.90;
  }

  int _silenceDistance(int anchorMs, int startMs, int endMs) {
    if (anchorMs < startMs) return startMs - anchorMs;
    if (anchorMs > endMs) return anchorMs - endMs;
    return 0;
  }

  double _structureScore(DjTrackProfile a, DjTrackProfile b, int outPos, int inPos) {
    final outgoingSection = _trustedSectionAt(a, outPos);
    final incomingSection = _trustedSectionAt(b, inPos);
    final ao = outgoingSection?.type ?? DjSectionType.unknown;
    final bi = incomingSection?.type ?? DjSectionType.unknown;
    final base = ao == DjSectionType.outro || ao == DjSectionType.breakdown
        ? 1.0
        : bi == DjSectionType.intro || bi == DjSectionType.breakdown
            ? 1.0
            : ao == DjSectionType.chorus && bi == DjSectionType.chorus
                ? 0.45
                : ao == DjSectionType.drop && bi == DjSectionType.drop
                    ? 0.35
                    : 0.65;
    return (base +
            _outgoingTrajectoryAdjustment(a, outgoingSection, outPos) +
            _incomingTrajectoryAdjustment(b, incomingSection))
        .clamp(0.0, 1.0)
        .toDouble();
  }

  // Trajectory is inferred only from adjacent, individually trusted sections.
  // A large analysis gap or overlap leaves the existing section-only score intact.
  DjSection? _nextTrustedSection(DjTrackProfile profile, DjSection current) {
    final next = profile.sections
        .where((section) =>
            _validSection(profile, section) &&
            section.startMs >= current.endMs)
        .toList()
      ..sort((x, y) => x.startMs.compareTo(y.startMs));
    if (next.isEmpty || next.first.startMs - current.endMs > 30000) return null;
    if (next.length > 1 && next[1].startMs == next.first.startMs) return null;
    return next.first;
  }

  double _incomingTrajectoryAdjustment(
    DjTrackProfile profile,
    DjSection? current,
  ) {
    if (current == null) return 0.0;
    final next = _nextTrustedSection(profile, current);
    if (next == null) return 0.0;
    if ((current.type == DjSectionType.intro ||
            current.type == DjSectionType.verse ||
            current.type == DjSectionType.preChorus ||
            current.type == DjSectionType.breakdown) &&
        next.type == DjSectionType.drop) {
      return 0.12;
    }
    if (current.type == DjSectionType.verse &&
        next.type == DjSectionType.chorus) {
      return 0.08;
    }
    return 0.0;
  }

  double _outgoingTrajectoryAdjustment(
    DjTrackProfile profile,
    DjSection? current,
    int anchorMs,
  ) {
    if (current == null) return 0.0;
    final remaining = current.endMs - anchorMs;
    // Avoid cutting a chorus/drop while substantial trusted material remains.
    if (remaining > 8000 &&
        (current.type == DjSectionType.chorus ||
            current.type == DjSectionType.drop)) {
      return -0.12;
    }
    // A build that is clearly heading into a drop should normally be allowed
    // to resolve before handing off; weak or distant next-section evidence
    // does not affect the score.
    final next = _nextTrustedSection(profile, current);
    if (current.type == DjSectionType.build &&
        next?.type == DjSectionType.drop &&
        remaining > 4000) {
      return -0.08;
    }
    return 0.0;
  }

  double _analysisConfidence(DjTrackProfile a, DjTrackProfile b) =>
      (a.analysisConfidence * 0.5 + b.analysisConfidence * 0.5).clamp(0.0, 1.0).toDouble();

  double _confidence(DjTrackProfile a, DjTrackProfile b, Map<String, double> s) {
    final evidence = s.entries
        .where((entry) => entry.key != 'psychic' || entry.value >= 0)
        .map((entry) => entry.value)
        .toList(growable: false);
    final known = evidence.where((value) => value > 0).length;
    return ((known / evidence.length) * _analysisConfidence(a, b))
        .clamp(0.0, 1.0).toDouble();
  }

  List<DjRiskType> _risks(DjTrackProfile a, DjTrackProfile b, int outPos, int inPos) {
    final risks = <DjRiskType>[];
    if ((a.spectrum.bassDensity - b.spectrum.bassDensity).abs() > 0.45) risks.add(DjRiskType.bassCollision);
    if ((a.energyAt(outPos) - b.energyAt(inPos)).abs() > 0.45) risks.add(DjRiskType.energyShock);
    if (_harmonicScore(a, b) < 0.3) risks.add(DjRiskType.harmonicConflict);
    if (_trustedSectionAt(a, outPos)?.type == DjSectionType.drop &&
        _trustedSectionAt(b, inPos)?.type == DjSectionType.drop) {
      risks.add(DjRiskType.structureCollision);
    }
    if (!a.beatGrid.usable || !b.beatGrid.usable) risks.add(DjRiskType.lowConfidence);
    final silenceScore = _outgoingSilenceScore(a, outPos);
    if (silenceScore > 0.5 && !_hasTrustedSilenceNear(a, outPos)) {
      risks.add(DjRiskType.silenceEvidenceMismatch);
    }
    // The PCM profile builder records drops and chorus boundaries as risky
    // entry points. Keep a full-energy incoming deck away from those moments
    // unless the measured point is distant or weakly supported.
    if (b.transitions.riskyPoints.any((point) =>
        point.confidence >= 0.65 && (point.timeMs - inPos).abs() <= 8000)) {
      risks.add(DjRiskType.riskyEntry);
    }
    return risks;
  }

  double _riskPenalty(List<DjRiskType> risks) {
    var penalty = 0.0;
    for (final risk in risks) {
      penalty += switch (risk) {
        DjRiskType.bassCollision => 0.12,
        DjRiskType.energyShock => 0.12,
        DjRiskType.harmonicConflict => 0.16,
        DjRiskType.structureCollision => 0.15,
        DjRiskType.tempoInstability => 0.10,
        DjRiskType.lowConfidence => 0.04,
        DjRiskType.silenceEvidenceMismatch => 0.10,
        DjRiskType.riskyEntry => 0.12,
      };
    }
    return penalty.clamp(0.0, 0.55).toDouble();
  }

  int _nextBeat(DjTrackProfile profile, int ms) {
    for (final beat in profile.beatGrid.beatMs) {
      if (beat >= ms) return beat;
    }
    final bpm = profile.beatGrid.bpm;
    if (bpm == null) return ms;
    final beatMs = 60000 / bpm;
    final first = profile.beatGrid.firstBeatMs ?? 0;
    final n = ((ms - first) / beatMs).ceil();
    return first + (n * beatMs).round();
  }

  int _nextPhrase(DjTrackProfile profile, int ms) {
    final grid = profile.beatGrid;
    final bpm = grid.bpm;
    if (bpm == null || !bpm.isFinite || bpm <= 0 ||
        grid.beatsPerPhrase <= 0) {
      return _nextBeat(profile, ms);
    }

    // Anchor phrase phase to the track-relative first beat, never to the
    // first item in a possibly truncated PCM window. A beatMs list may begin
    // halfway through a phrase, so using its list index modulo phrase length
    // can incorrectly promote an arbitrary stored beat to a phrase boundary.
    final first = grid.firstBeatMs ?? 0;
    final phraseMs = (60000 / bpm) * grid.beatsPerPhrase;
    if (!phraseMs.isFinite || phraseMs <= 0) return _nextBeat(profile, ms);
    final phraseNumber = ((ms - first) / phraseMs).ceil();
    final boundary = first + (phraseNumber * phraseMs).round();
    return boundary < ms ? boundary + phraseMs.round() : boundary;
  }

  // Section labels are produced by partial/windowed analysis in some paths.
  // Only let well-formed, sufficiently confident regions steer the DJ.
  static const double _minimumSectionConfidence = 0.65;

  bool _validSection(DjTrackProfile profile, DjSection section) {
    final duration = profile.durationMs;
    return section.startMs >= 0 &&
        section.endMs > section.startMs &&
        section.durationMs >= 1000 &&
        (duration == null || section.endMs <= duration) &&
        section.confidence.isFinite &&
        section.confidence >= _minimumSectionConfidence &&
        section.confidence <= 1.0 &&
        section.energy.isFinite &&
        section.energy >= 0.0 &&
        section.energy <= 1.0;
  }

  DjSection? _trustedSectionAt(DjTrackProfile profile, int positionMs) {
    final matches = profile.sections.where((section) =>
        _validSection(profile, section) &&
        positionMs >= section.startMs &&
        positionMs < section.endMs);
    // Overlapping trusted labels are ambiguous; don't arbitrarily pick one.
    final iterator = matches.iterator;
    if (!iterator.moveNext()) return null;
    final selected = iterator.current;
    if (iterator.moveNext()) return null;
    return selected;
  }

  DjSection? _findSection(DjTrackProfile profile, DjSectionType type) {
    for (final section in profile.sections) {
      if (section.type == type && _validSection(profile, section)) return section;
    }
    return null;
  }

  DjTransitionCandidate _fallback(
    DjTrackProfile b,
    int duration, {
    required DjTrackProfile outgoing,
    required int outgoingPositionMs,
    required int maxDurationMs,
    bool allowReviewedLateCue = false,
  }) {
    final incomingStart = _bestIncomingAnchor(b, allowReviewedLateCue: allowReviewedLateCue);
    var boundedDuration = duration.clamp(2000, maxDurationMs < 2000 ? 2000 : maxDurationMs).toInt();
    final outgoingAvailable = outgoing.durationMs == null
        ? null
        : outgoing.durationMs! - outgoingPositionMs;
    final incomingAvailable = b.durationMs == null
        ? null
        : b.durationMs! - incomingStart;
    if (outgoingPositionMs < 0 || incomingStart < 0) {
      boundedDuration = 0;
    }
    if (outgoingAvailable != null && outgoingAvailable < boundedDuration) {
      boundedDuration = outgoingAvailable;
    }
    if (incomingAvailable != null && incomingAvailable < boundedDuration) {
      boundedDuration = incomingAvailable;
    }
    if (boundedDuration < 2000) boundedDuration = 0;
    return DjTransitionCandidate(
      kind: DjTransitionKind.safeCrossfade,
      outgoingStartMs: outgoingPositionMs,
      incomingStartMs: incomingStart,
      durationMs: boundedDuration,
      score: 0.5,
      confidence: 0.5,
    );
  }
}
