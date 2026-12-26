import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'playback_engine_session.dart';
import 'playback_backend.dart';
import '../dj_engine/core/dj_types.dart';
import '../dj_engine/core/dj_policy.dart';
import '../models/dj_sfx_asset_catalog.dart';
import 'dj_sfx_selection_policy.dart';
import 'dj_sfx_integrity_check_cache.dart';

double djSfxAuxiliaryDuckForProgress(double t) {
  final progress = t.isFinite ? t.clamp(0.0, 1.6).toDouble() : 1.6;
  return progress <= 1.0 ? 1.0 - progress * 0.85 : 0.15;
}


/// Transition SFX — engine FX + optional one-shot sample packs.
/// Conservative base gain for one-shot DJ samples, before transition ducking.
/// Scores outside the expected range (or non-finite scores) are normalized safely.
@visibleForTesting
double djSfxOneShotVolumeForEnergy(double score) {
  final normalized = score.isFinite ? score.clamp(0.0, 1.0).toDouble() : 0.5;
  if (normalized >= 0.85) return 0.08;
  if (normalized >= 0.70) return 0.10;
  return 0.12;
}

enum DjSfxPreset {
  echo,
  flanger,
  phaser,
  vinylStop,
  rewind,
  filterOpen,
  filterClose,
  tightGlue,
  dryEcho,
  airHorn,
  gunshot,
  vinylScratch,
  repeat,
  repeatRestart,
  scratch,
  stutter,
  beatRepeat,
  retrigger,
  brake,
  whoosh,
  impact,
}

class DjSfxRack {
  static final DjSfxIntegrityCheckCache _sampleIntegrityChecks =
      DjSfxIntegrityCheckCache();
  static Future<DjSfxAssetCatalog>? _catalogLoad;

  DjSfxRack({math.Random? random, DjSfxSelectionPolicy selectionPolicy = const DjSfxSelectionPolicy()})
      : _rng = random ?? math.Random(),
        _selectionPolicy = selectionPolicy;

  final math.Random _rng;
  final DjSfxSelectionPolicy _selectionPolicy;
  DjSfxPersonality personality = DjSfxPersonality.balanced;
  final List<String> _recentCatalogAssetIds = <String>[];
  final List<String> _recentCatalogCategories = <String>[];
  String? _lastCatalogCategory;
  String? get lastSelectedCatalogAssetId => _recentCatalogAssetIds.isEmpty ? null : _recentCatalogAssetIds.last;
  String lastSfxOutcome = 'not_attempted';
  String? lastSfxError;
  final Map<DjSfxPreset, int> _usageCounts = <DjSfxPreset, int>{};
  DjSfxPreset? activePreset;
  bool engaged = false;
  bool _eqTouched = false;
  PlaybackEngineSession? _playbackSession;
  int _oneshotGen = 0;
  double _oneshotBaseVolume = 0.0;
  bool _auxiliaryOneShotActive = false;
  int _delayedSfxGen = 0;
  int _trackFxGen = 0;
  int _engageGen = 0;
  int _scratchGeneration = 0;
  bool _scratchActionRunning = false;
  bool _trackActionRunning = false;
  PlaybackEngineSession? _trackAutomationSession;
  double _trackAutomationOriginalSpeed = 1.0;
  List<int> _beatMs = const <int>[];
  List<int> _phraseAnchors = const <int>[];
  String? _automaticFxDeckId;
  String? _automaticFxMediaId;

  static const presets = DjSfxPreset.values;

  /// Asset paths for sample-based presets.
  static const sampleAssets = <DjSfxPreset, String>{
    // Legacy preset IDs remain compatible but now resolve to canonical pack assets.
    DjSfxPreset.airHorn: 'assets/sfx/catalog/celebration/celebration-celebration-fireworks-c1b40f6c1c.wav',
    DjSfxPreset.gunshot: 'assets/sfx/catalog/cinematic-hits/cinematic-hits-cinematic-drum-big-1f6f457da2.wav',
    DjSfxPreset.vinylScratch: 'assets/sfx/catalog/digital/digital-digital-glitch-clear-0160031c5d.wav',
    DjSfxPreset.rewind: 'assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav',
    DjSfxPreset.whoosh: 'assets/sfx/catalog/whooshes/whooshes-whoosh-medium-medium-f044a68bb4.wav',
    DjSfxPreset.impact: 'assets/sfx/catalog/impacts/impacts-impact-heavy-firm-c819342771.wav',
  };

  bool _isSample(DjSfxPreset p) => sampleAssets.containsKey(p);

  static const _safePresets = <DjSfxPreset>[
    DjSfxPreset.tightGlue,
    DjSfxPreset.dryEcho,
    DjSfxPreset.echo,
    DjSfxPreset.filterOpen,
    DjSfxPreset.filterClose,
  ];

  static const _balancedPresets = <DjSfxPreset>[
    DjSfxPreset.tightGlue,
    DjSfxPreset.dryEcho,
    DjSfxPreset.echo,
    DjSfxPreset.flanger,
    DjSfxPreset.filterOpen,
    DjSfxPreset.filterClose,
    DjSfxPreset.whoosh,
    DjSfxPreset.rewind,
    DjSfxPreset.vinylStop,
  ];

  static const _musicalPresets = <DjSfxPreset>[
    DjSfxPreset.airHorn,
    DjSfxPreset.gunshot,
    DjSfxPreset.tightGlue,
    DjSfxPreset.echo,
    DjSfxPreset.flanger,
    DjSfxPreset.phaser,
    // Scratch is only an explicit native PCM action; never roulette-selected.
    DjSfxPreset.whoosh,
    DjSfxPreset.impact,
    // Audible scratching is reserved for the timestamped PCM platter path.
    // Never substitute a recorded vinylScratch sample or seek-based scratch
    // approximation in automatic transitions.
    DjSfxPreset.stutter,
    DjSfxPreset.brake,
    // Repeat SFX seeks the outgoing player during a live fade; keep it out
    // of the automatic candidate pool until that interaction is redesigned.
    DjSfxPreset.beatRepeat,
  ];

  List<DjSfxPreset> _bagFor(DjAggressiveness aggressiveness) {
    return switch (aggressiveness) {
      DjAggressiveness.safe => _safePresets,
      DjAggressiveness.balanced => _balancedPresets,
      DjAggressiveness.musical => _musicalPresets,
    };
  }

  /// If the preferred effect has already been used twice, rotate to an
  /// underused effect from the same aggressiveness pool when possible.
  DjSfxPreset _applyUsageFairness(
    DjSfxPreset preferred, {
    required DjAggressiveness aggressiveness,
  }) {
    if ((_usageCounts[preferred] ?? 0) < 2) return preferred;
    final alternatives = _bagFor(aggressiveness)
        .where((preset) =>
            preset != preferred && (_usageCounts[preset] ?? 0) < 2)
        .toList();
    if (alternatives.isEmpty) return preferred;
    final lowestCount = alternatives
        .map((preset) => _usageCounts[preset] ?? 0)
        .reduce((a, b) => a < b ? a : b);
    final leastUsed = alternatives
        .where((preset) => (_usageCounts[preset] ?? 0) == lowestCount)
        .toList();
    return leastUsed[_rng.nextInt(leastUsed.length)];
  }

  DjSfxPreset pickRandom({
    double energyScore = 0.5,
    DjAggressiveness aggressiveness = DjAggressiveness.balanced,
  }) {
    final bag = _bagFor(aggressiveness);
    final high = energyScore >= 0.75;
    final weights = <DjSfxPreset, int>{};
    for (final p in bag) {
      var w = 2;
      if (p == DjSfxPreset.tightGlue || p == DjSfxPreset.dryEcho) w = 4;
      if (p == DjSfxPreset.airHorn || p == DjSfxPreset.gunshot) w = high ? 1 : 0;
      if (p == DjSfxPreset.stutter || p == DjSfxPreset.beatRepeat) w = high ? 2 : 1;
      if (w > 0) weights[p] = w;
    }
    if (weights.isEmpty) return DjSfxPreset.tightGlue;
    final total = weights.values.fold<int>(0, (a, b) => a + b);
    var r = _rng.nextInt(total);
    for (final e in weights.entries) {
      r -= e.value;
      if (r < 0) return e.key;
    }
    return DjSfxPreset.tightGlue;
  }

  Future<void> engage({
    required double energyScore,
    DjSfxPreset? preset,
    List<int> beatMs = const <int>[],
    List<DjSection> sections = const <DjSection>[],
    DjTransitionKind? transitionKind,
    DjAggressiveness aggressiveness = DjAggressiveness.balanced,
    PlaybackEngineSession? playbackSession,
    String? physicalDeckId,
    String? expectedMediaId,
  }) async {
    lastSfxOutcome = 'not_attempted';
    lastSfxError = null;
    // Do not let two transition effects mutate the same player/EQ at once.
    if (engaged || _eqTouched) {
      await restore(
        playbackSession: _playbackSession,
      );
    }
    _playbackSession = playbackSession;
    _automaticFxDeckId = physicalDeckId;
    _automaticFxMediaId = expectedMediaId;
    final generation = ++_engageGen;
    final score =
        energyScore.isFinite ? energyScore.clamp(0.0, 1.0).toDouble() : 0.5;
    DjSfxAsset? catalogAsset;
    final catalogSelectionAttempted =
        preset == null && playbackSession is PlaybackAuxiliaryEffectsBackend;
    // Catalogue samples are selected only for the canonical Media3 auxiliary
    // capability. A missing catalogue or decoder capability fails closed.
    if (catalogSelectionAttempted) {
      try {
        final catalog = await (_catalogLoad ??= DjSfxAssetCatalog.load());
        if (generation != _engageGen) return;
        final currentPositionMs = playbackSession!.position.inMilliseconds;
        DjSection? currentSection;
        for (final section in sections) {
          if (currentPositionMs >= section.startMs &&
              currentPositionMs < section.endMs) {
            currentSection = section;
            break;
          }
        }
        catalogAsset = _selectionPolicy.select(
          assets: catalog.assets,
          personality: personality,
          energyScore: score,
          transitionKind: transitionKind,
          section: currentSection,
          random: _rng,
          recentAssetIds: _recentCatalogAssetIds.toSet(),
          recentCategories: _recentCatalogCategories.toSet(),
          previousCategory: _lastCatalogCategory,
        );
        if (catalogAsset != null) {
          _recentCatalogAssetIds.add(catalogAsset.id);
          if (_recentCatalogAssetIds.length > 12) {
            _recentCatalogAssetIds.removeAt(0);
          }
          _lastCatalogCategory = catalogAsset.category;
          _recentCatalogCategories.add(catalogAsset.category);
          if (_recentCatalogCategories.length > 4) {
            _recentCatalogCategories.removeAt(0);
          }
        }
      } catch (error) {
        _catalogLoad = null;
        debugPrint('DjSfxRack catalogue selection unavailable: $error');
      }
    }
    // Media3 session effects are restricted to capabilities implemented by
    // its canonical service session; track automation uses serialized seek/speed.
    if (catalogSelectionAttempted) {
      lastSfxOutcome = catalogAsset == null ? 'skipped_by_policy' : 'selected';
    } else if (preset == null) {
      lastSfxOutcome = 'no_catalog_capability';
    } else {
      lastSfxOutcome = _isSample(preset) ? 'selected_legacy_sample' : 'effect_only';
    }
    final requested = preset ??
        (catalogSelectionAttempted && catalogAsset == null
            ? DjSfxPreset.tightGlue
            : _pickPhraseAwarePreset(
                energyScore: score,
                transitionKind: transitionKind,
                sections: sections,
                positionMs: playbackSession?.position.inMilliseconds ?? 0,
                aggressiveness: aggressiveness,
              ));

    // Legacy repeat/repeat-restart are still kept out of automatic selection
    // until the user has explicitly opted into track automation. Media3's
    // serialized session path now owns and cancels those operations.
    final hasNativePcmScratch = playbackSession is PlaybackDjScratchSession &&
        playbackSession is PlaybackDjScratchReadinessSession &&
        playbackSession is PlaybackDjScratchReleaseSession;
    final pcmSafeRequested = requested == DjSfxPreset.scratch && !hasNativePcmScratch
        ? DjSfxPreset.whoosh
        : requested;
    final preferred = playbackSession != null
        ? pcmSafeRequested
        : switch (pcmSafeRequested) {
            DjSfxPreset.repeat || DjSfxPreset.repeatRestart =>
              aggressiveness == DjAggressiveness.safe
                  ? DjSfxPreset.tightGlue
                  : (score >= 0.75 ? DjSfxPreset.whoosh : DjSfxPreset.echo),
            _ => requested,
          };
    final sessionSafePreset = playbackSession == null
        ? preferred
        : (_usesEq(preferred) || _isSample(preferred) ||
                _usesTrackManipulation(preferred) ||
                preferred == DjSfxPreset.tightGlue ||
                preferred == DjSfxPreset.echo || preferred == DjSfxPreset.dryEcho ||
                preferred == DjSfxPreset.flanger || preferred == DjSfxPreset.phaser
            ? preferred
            : (transitionKind == DjTransitionKind.outroIntro
                ? DjSfxPreset.filterClose
                : DjSfxPreset.filterOpen));
    activePreset = playbackSession == null
        ? _applyUsageFairness(sessionSafePreset, aggressiveness: aggressiveness)
        : sessionSafePreset;
    _usageCounts[activePreset!] = (_usageCounts[activePreset!] ?? 0) + 1;
    engaged = true;
    _eqTouched = false;
    _beatMs = List<int>.from(beatMs)..sort();
    _phraseAnchors = _buildPhraseAnchors(_beatMs);
    try {
      if (_usesEq(activePreset!) && playbackSession != null) {
        // Mark EQ as touched before the first await so restore can recover even
        // if cancellation arrives between applying the two engine equalizers.
        _eqTouched = true;
        await _applyDeckEqAt(
          playbackSession,
          'active',
          0.0,
          isCurrent: () => generation == _engageGen && engaged,
        );
        if (generation != _engageGen || !engaged) return;
        await _applyDeckEqAt(
          playbackSession,
          'standby',
          0.0,
          isCurrent: () => generation == _engageGen && engaged,
        );
        if (generation != _engageGen || !engaged) return;
      }
      // Auxiliary samples and track automation are routed only through the
      // canonical Media3 session. No secondary Flutter audio player is created.
      if (playbackSession != null) {
        if (catalogAsset != null) {
          await _playCatalogOneShot(catalogAsset, score);
        } else if (preset != null && _isSample(activePreset!)) {
          // Explicit legacy preset requests retain their verified asset mapping.
          await _playOneshot(activePreset!, score);
        }
      }
      if (playbackSession != null) {
        await _applyRealtimeFxAt(
          0.0,
          score,
          playbackSession,
          isCurrent: () => generation == _engageGen && engaged,
        );
      }
      if (playbackSession != null && activePreset == DjSfxPreset.scratch) {
        // Automatic scratch is real PCM cursor motion plus the native release
        // handoff. Never fall back to recorded scratch or seek automation.
        await _runPcmScratchOnSession(playbackSession);
      } else if (playbackSession != null && _usesTrackManipulation(activePreset!)) {
        unawaited(_runTrackManipulationOnSession(activePreset!, playbackSession));
      }
    } catch (e) {
      lastSfxOutcome = 'failed';
      lastSfxError = e.toString();
      debugPrint('DjSfxRack.engage: $e');
    }
  }

  Future<void> tick(
    double t, {
    double energyScore = 0.5,
    PlaybackEngineSession? playbackSession,
  }) async {
    if (!engaged || activePreset == null) return;
    final generation = _engageGen;
    bool isCurrent() => generation == _engageGen && engaged;
    final score =
        energyScore.isFinite ? energyScore.clamp(0.0, 1.0).toDouble() : 0.5;
    try {
      final session = playbackSession ?? _playbackSession;
      if (session == null) return;
      await _applyRealtimeFxAt(t, score, session, isCurrent: isCurrent);
      if (!isCurrent() || activePreset == null) return;
      if (_usesEq(activePreset!)) {
        _eqTouched = true;
        await _applyDeckEqAt(session, 'active', t, isCurrent: isCurrent);
        if (!isCurrent()) return;
        await _applyDeckEqAt(session, 'standby', t, isCurrent: isCurrent);
        if (!isCurrent()) return;
      }
      // Duck the service-owned auxiliary sample under the incoming rise.
      if (_auxiliaryOneShotActive && _oneshotBaseVolume > 0) {
        final duck = djSfxAuxiliaryDuckForProgress(t);
        final volume = (_oneshotBaseVolume * duck).clamp(0.0, 0.14);
        try {
          final candidate = playbackSession ?? _playbackSession;
          if (candidate is PlaybackAuxiliaryEffectsBackend) {
            final auxiliary = candidate as PlaybackAuxiliaryEffectsBackend;
            await auxiliary.setAuxiliarySoundVolume(volume);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Immediately invalidates an in-flight Media3 track automation sequence.
  /// The generation is advanced before the first await, so a manual transport
  /// command queued immediately after this call cannot be followed by a stale
  /// DJ seek/rate step. The captured playback rate is restored on the same
  /// serialized session command lane.
  Future<void> cancelTrackAutomation() async {
    ++_trackFxGen;
    _trackActionRunning = false;
    final session = _trackAutomationSession;
    _trackAutomationSession = null;
    ++_scratchGeneration;
    if (_scratchActionRunning) {
      _scratchActionRunning = false;
      final scratchSession = _playbackSession;
      if (scratchSession is PlaybackDjScratchReleaseSession) {
        try {
          await (scratchSession as PlaybackDjScratchReleaseSession)
              .abortDjScratchReleaseCapture();
        } catch (_) {}
      }
    }
    if (session == null) return;
    try {
      await session.setPlaybackSpeed(_trackAutomationOriginalSpeed);
    } catch (_) {}
  }

  Future<void> restore({
    PlaybackEngineSession? playbackSession,
  }) async {
    ++_delayedSfxGen;
    ++_oneshotGen;
    ++_engageGen;
    ++_scratchGeneration;
    // Cancel before any effect teardown awaits; stale track automation cannot
    // enqueue another seek/rate command behind a user's transport operation.
    await cancelTrackAutomation();
    final hadActiveEffects = engaged || _eqTouched;
    if (!hadActiveEffects) {
      await _stopOneshot();
      return;
    }
    final session = playbackSession ?? _playbackSession;
    if (_scratchActionRunning && session is PlaybackDjScratchReleaseSession) {
      _scratchActionRunning = false;
      await (session as PlaybackDjScratchReleaseSession).abortDjScratchReleaseCapture();
    }
    Future<void> attemptRestore(String stage, Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        debugPrint('DjSfxRack.restore ($stage): $error');
      }
    }
    // Clear the per-deck PCM effect independently from the EQ and auxiliary
    // sample paths. A failed clear must not prevent the remaining cleanup.
    final fxDeckId = _automaticFxDeckId;
    final fxMediaId = _automaticFxMediaId;
    if (session is PlaybackDjDeckSession && fxDeckId != null && fxMediaId != null) {
      final djDeckSession = session as PlaybackDjDeckSession;
      await attemptRestore(
        'clear_automatic_pcm_fx',
        () => djDeckSession.clearAutomaticDjFx(
          deckId: fxDeckId,
          expectedMediaId: fxMediaId,
        ),
      );
    }
    // Teardown is deliberately independent. A failed auxiliary stop or one
    // deck's overlay clear must never prevent cleanup of the other deck.
    await attemptRestore('stop_oneshot', _stopOneshot);
    if (_eqTouched) {
      if (session != null) {
        await attemptRestore(
          'clear_active_overlay',
          () => session.clearDeckEqOverlay(deck: 'active'),
        );
        await attemptRestore(
          'clear_standby_overlay',
          () => session.clearDeckEqOverlay(deck: 'standby'),
        );
      }
    }
    // Keep the final state reset in one place even when every native
    // cleanup operation fails; the next engage starts with a fresh generation.
    engaged = false;
    _eqTouched = false;
    activePreset = null;
    _playbackSession = null;
    _automaticFxDeckId = null;
    _automaticFxMediaId = null;
    _beatMs = const <int>[];
    _phraseAnchors = const <int>[];
  }

  /// Schedule an actual-track SFX without blocking transition playback.
  Future<void> engageDelayed({
    required Duration delay,
    required double energyScore,
    DjSfxPreset? preset,
    List<int> beatMs = const <int>[],
    List<DjSection> sections = const <DjSection>[],
    DjTransitionKind? transitionKind,
    DjAggressiveness aggressiveness = DjAggressiveness.balanced,
    PlaybackEngineSession? playbackSession,
    String? physicalDeckId,
    String? expectedMediaId,
  }) async {
    final gen = ++_delayedSfxGen;
    try {
      await Future<void>.delayed(delay);
      // Cancelled by restore() (gen bump) or a newer schedule — do not engage.
      if (gen != _delayedSfxGen) return;
      await engage(
        energyScore: energyScore,
        preset: preset,
        beatMs: beatMs,
        sections: sections,
        transitionKind: transitionKind,
        aggressiveness: aggressiveness,
        playbackSession: playbackSession,
        physicalDeckId: physicalDeckId,
        expectedMediaId: expectedMediaId,
      );
    } catch (e) {
      debugPrint('DjSfxRack.engageDelayed: $e');
    }
  }

  Future<void> _verifySampleAsset(String path) =>
      _sampleIntegrityChecks.verify(path, () async {
        final catalog = await DjSfxAssetCatalog.load();
        final matches = catalog.assets.where(
          (asset) => asset.path == path && asset.usage == 'dj',
        );
        if (matches.length != 1) {
          throw FormatException('DJ SFX path is not uniquely approved: $path');
        }
        await matches.single.loadVerifiedBytes();
      });

  Future<void> _playOneshot(DjSfxPreset preset, double score) async {
    final path = sampleAssets[preset];
    if (path == null) return;
    await _playVerifiedAssetOneShot(
      path: path,
      durationMs: 900,
      label: preset.name,
      score: score,
    );
  }

  Future<void> _playCatalogOneShot(DjSfxAsset asset, double score) async {
    await _playVerifiedAssetOneShot(
      path: asset.path,
      durationMs: asset.durationMs,
      label: asset.id,
      score: score,
    );
  }

  Future<void> _playVerifiedAssetOneShot({
    required String path,
    required int durationMs,
    required String label,
    required double score,
  }) async {
    final candidate = _playbackSession;
    if (candidate is! PlaybackAuxiliaryEffectsBackend) {
      lastSfxOutcome = 'unsupported_backend';
      lastSfxError = 'The active playback session does not support auxiliary SFX.';
      return;
    }
    final auxiliary = candidate as PlaybackAuxiliaryEffectsBackend;
    final gen = ++_oneshotGen;
    try {
      await _stopOneshot();
      if (gen != _oneshotGen || !engaged) return;
      // Verify exact bundled bytes before Media3 receives the asset URI.
      await _verifySampleAsset(path);
      if (gen != _oneshotGen || !engaged) return;
      _oneshotBaseVolume = djSfxOneShotVolumeForEnergy(score);
      final assetUri = Uri.parse('asset:///flutter_assets/$path');
      lastSfxOutcome = 'play_requested';
      await auxiliary.playAuxiliarySound(assetUri, volume: _oneshotBaseVolume);
      if (gen != _oneshotGen || !engaged) {
        await auxiliary.stopAuxiliarySound();
        return;
      }
      _auxiliaryOneShotActive = true;
      lastSfxOutcome = 'accepted_by_backend';
      final boundedDuration = durationMs.clamp(150, 10000).toInt();
      Future<void>.delayed(Duration(milliseconds: boundedDuration), () async {
        if (gen != _oneshotGen) return;
        await _stopOneshot();
      });
    } catch (e) {
      lastSfxOutcome = 'failed';
      lastSfxError = e.toString();
      debugPrint('DjSfxRack Media3 oneshot $label: $e');
      rethrow;
    }
  }

  Future<void> _stopOneshot() async {
    _oneshotBaseVolume = 0.0;
    if (_auxiliaryOneShotActive) {
      _auxiliaryOneShotActive = false;
      final candidate = _playbackSession;
      if (candidate is PlaybackAuxiliaryEffectsBackend) {
        final auxiliary = candidate as PlaybackAuxiliaryEffectsBackend;
        try {
          await auxiliary.stopAuxiliarySound();
        } catch (_) {}
      }
    }
  }

  bool _usesTrackManipulation(DjSfxPreset p) =>
      p == DjSfxPreset.repeat ||
      p == DjSfxPreset.repeatRestart ||
      p == DjSfxPreset.vinylStop ||
      p == DjSfxPreset.scratch ||
      p == DjSfxPreset.stutter ||
      p == DjSfxPreset.beatRepeat ||
      p == DjSfxPreset.retrigger ||
      p == DjSfxPreset.brake;

  /// Performs DJ track automation through the canonical session only.
  /// Every seek/rate step is generation-guarded; restore() invalidates the
  /// sequence and restores the session's captured playback rate.
  Future<void> _runTrackManipulationOnSession(
    DjSfxPreset preset,
    PlaybackEngineSession session,
  ) async {
    if (_trackActionRunning) return;
    final gen = ++_trackFxGen;
    final originalSpeed = session.playbackSpeed.clamp(0.5, 2.0).toDouble();
    final current = session.position.inMilliseconds;
    if (current < 120) return;
    _trackActionRunning = true;
    _trackAutomationSession = session;
    _trackAutomationOriginalSpeed = originalSpeed;
    bool currentAction() => gen == _trackFxGen && engaged && identical(_trackAutomationSession, session);
    Future<void> seekTo(int milliseconds) async {
      if (!currentAction()) return;
      await session.seek(Duration(milliseconds: math.max(0, milliseconds)));
    }
    Future<void> setSpeed(double speed) async {
      if (!currentAction()) return;
      await session.setPlaybackSpeed(speed.clamp(0.5, 2.0).toDouble());
    }
    Future<void> pauseFor(int milliseconds) => Future<void>.delayed(Duration(milliseconds: milliseconds));
    try {
      if (preset == DjSfxPreset.repeat || preset == DjSfxPreset.repeatRestart) {
        final anchor = _musicalPhraseAnchor(current);
        final slice = _musicalSliceMs(anchor);
        final repeatAnchor = math.max(0, anchor - slice);
        for (var i = 0; i < 3; i++) {
          if (!currentAction()) return;
          await seekTo(repeatAnchor);
          await setSpeed(originalSpeed);
          await pauseFor(680);
        }
        if (preset == DjSfxPreset.repeatRestart && currentAction()) {
          await seekTo(0);
          await setSpeed(originalSpeed);
        }
        return;
      }
      if (preset == DjSfxPreset.stutter || preset == DjSfxPreset.beatRepeat) {
        final anchor = _musicalAnchor(current);
        final beat = _musicalSliceMs(anchor);
        final slice = preset == DjSfxPreset.stutter ? (beat ~/ 2).clamp(120, 700) : beat.clamp(250, 1400);
        final start = math.max(0, anchor - slice);
        final count = preset == DjSfxPreset.stutter ? 5 : 4;
        for (var i = 0; i < count; i++) {
          if (!currentAction()) return;
          await seekTo(start);
          await setSpeed(originalSpeed);
          await pauseFor(slice);
        }
        return;
      }
      if (preset == DjSfxPreset.retrigger) {
        final anchor = _musicalAnchor(current);
        final beat = _musicalSliceMs(anchor);
        final start = math.max(0, anchor - beat);
        for (var i = 0; i < 3; i++) {
          if (!currentAction()) return;
          await seekTo(start);
          await setSpeed(originalSpeed);
          await pauseFor(beat.clamp(250, 1400));
        }
        return;
      }
      if (preset == DjSfxPreset.brake || preset == DjSfxPreset.vinylStop) {
        for (final multiplier in <double>[0.94, 0.82, 0.70, 0.58, 0.50]) {
          if (!currentAction()) return;
          await setSpeed(originalSpeed * multiplier);
          await pauseFor(110);
        }
        return;
      }
      final center = _musicalPhraseAnchor(current);
      const strokes = <int>[120, -100, 150, -130, 80];
      for (final delta in strokes) {
        if (!currentAction()) return;
        await seekTo(center + delta);
        await setSpeed(originalSpeed * (delta >= 0 ? 1.55 : 0.62));
        await pauseFor(115);
      }
    } catch (e) {
      debugPrint('DjSfxRack Media3 track manipulation $preset: $e');
    } finally {
      if (gen == _trackFxGen) {
        if (identical(_trackAutomationSession, session)) {
          try {
            await session.setPlaybackSpeed(originalSpeed);
          } catch (_) {}
          _trackAutomationSession = null;
        }
        _trackActionRunning = false;
      }
    }
  }

  int _musicalAnchor(int currentMs) {
    if (_beatMs.isEmpty) return math.max(0, currentMs - 350);
    var best = _beatMs.first;
    var distance = (best - currentMs).abs();
    for (final beat in _beatMs) {
      if (beat > currentMs + 900) break;
      final d = (beat - currentMs).abs();
      if (d < distance) { best = beat; distance = d; }
    }
    return math.max(0, best);
  }

  int _musicalSliceMs(int anchorMs) {
    final i = _beatMs.indexOf(anchorMs);
    if (i < 0 || i + 1 >= _beatMs.length) return 700;
    return (_beatMs[i + 1] - _beatMs[i]).clamp(250, 1400);
  }

  DjSfxPreset _pickPhraseAwarePreset({
    required double energyScore,
    DjTransitionKind? transitionKind,
    List<DjSection> sections = const <DjSection>[],
    int positionMs = 0,
    DjAggressiveness aggressiveness = DjAggressiveness.balanced,
  }) {
    if (aggressiveness == DjAggressiveness.safe) {
      return switch (transitionKind) {
        DjTransitionKind.safeCrossfade => DjSfxPreset.dryEcho,
        DjTransitionKind.outroIntro => DjSfxPreset.filterClose,
        DjTransitionKind.energyBridge => DjSfxPreset.echo,
        _ => DjSfxPreset.tightGlue,
      };
    }

    DjSection? section;
    for (final s in sections) {
      if (positionMs >= s.startMs && positionMs < s.endMs) {
        section = s;
        break;
      }
    }

    DjSfxPreset chosen = switch (transitionKind) {
      DjTransitionKind.breakdownDrop =>
        energyScore >= 0.72 ? DjSfxPreset.impact : DjSfxPreset.whoosh,
      DjTransitionKind.phraseBlend => section?.type == DjSectionType.breakdown
          ? DjSfxPreset.repeatRestart
          : DjSfxPreset.repeat,
      DjTransitionKind.beatBlend => energyScore >= 0.90
          ? DjSfxPreset.phaser
          : (energyScore >= 0.78 ? DjSfxPreset.flanger : DjSfxPreset.echo),
      DjTransitionKind.energyBridge => energyScore >= 0.92
          ? DjSfxPreset.scratch
          : (energyScore >= 0.75 ? DjSfxPreset.whoosh : DjSfxPreset.echo),
      DjTransitionKind.outroIntro => energyScore >= 0.82
          ? DjSfxPreset.brake
          : (energyScore >= 0.75 ? DjSfxPreset.filterClose : DjSfxPreset.echo),
      DjTransitionKind.safeCrossfade => DjSfxPreset.dryEcho,
      null => pickRandom(
          energyScore: energyScore,
          aggressiveness: aggressiveness,
        ),
    };

    if (aggressiveness == DjAggressiveness.balanced) {
      const banned = {
        DjSfxPreset.airHorn,
        DjSfxPreset.gunshot,
        DjSfxPreset.stutter,
        DjSfxPreset.beatRepeat,
        DjSfxPreset.scratch,
        DjSfxPreset.repeatRestart,
        DjSfxPreset.brake,
      };
      if (banned.contains(chosen)) {
        chosen = energyScore >= 0.75 ? DjSfxPreset.whoosh : DjSfxPreset.tightGlue;
      }
    }

    final bag = _bagFor(aggressiveness);
    // Explicit energy-bridge scratch is not in the roulette pool. It is
    // admitted only by engage() when all native PCM scratch capabilities exist.
    if (chosen == DjSfxPreset.scratch &&
        aggressiveness == DjAggressiveness.musical) {
      return chosen;
    }
    if (!bag.contains(chosen)) {
      return pickRandom(
        energyScore: energyScore,
        aggressiveness: aggressiveness,
      );
    }
    return chosen;
  }
  List<int> _buildPhraseAnchors(List<int> beats) {
    if (beats.length < 16) return const <int>[];
    final result = <int>[];
    for (var i = 0; i < beats.length; i += 16) {
      result.add(beats[i]);
    }
    return result;
  }

  int _musicalPhraseAnchor(int currentMs) {
    if (_phraseAnchors.isEmpty) return _musicalAnchor(currentMs);
    var best = _phraseAnchors.first;
    var distance = (best - currentMs).abs();
    for (final anchor in _phraseAnchors) {
      if (anchor > currentMs + 1400) break;
      final d = (anchor - currentMs).abs();
      if (d < distance) {
        best = anchor;
        distance = d;
      }
    }
    return math.max(0, best);
  }

  bool _usesEq(DjSfxPreset p) =>
      p == DjSfxPreset.filterOpen || p == DjSfxPreset.filterClose;

  double _envelope(double t) {
    if (t <= 0) return 0.0;
    if (t < 0.15) return (t / 0.15).clamp(0.0, 1.0);
    if (t <= 1.0) return 1.0;
    return ((1.55 - t) / 0.55).clamp(0.0, 1.0);
  }

  Future<void> _runPcmScratchOnSession(PlaybackEngineSession session) async {
    final deckId = _automaticFxDeckId;
    final mediaId = _automaticFxMediaId;
    if (deckId == null || mediaId == null ||
        session is! PlaybackDjScratchSession ||
        session is! PlaybackDjScratchReadinessSession ||
        session is! PlaybackDjScratchReleaseSession) return;
    final scratch = session as PlaybackDjScratchSession;
    final readiness = session as PlaybackDjScratchReadinessSession;
    final release = session as PlaybackDjScratchReleaseSession;
    final generation = ++_scratchGeneration;
    bool current() => generation == _scratchGeneration && engaged;
    var captureStarted = false;
    var scratchStarted = false;
    var handedOff = false;
    _scratchActionRunning = true;
    try {
      if (!await readiness.isDjScratchControlReady(
        deckId: deckId,
        expectedMediaId: mediaId,
      )) return;
      if (!current() || session.position < const Duration(milliseconds: 100)) return;

      // Capture begins before the first scratch frame so the release splice
      // contains the actual post-DSP platter audio, not a prerecorded sample.
      await release.beginDjScratchReleaseCapture(
        deckId: deckId,
        expectedMediaId: mediaId,
      );
      captureStarted = true;
      if (!current()) return;

      // ExoPlayer's session.position can be decoder-ahead of the audible
      // AudioTrack head. The scratch renderer only accepts anchors covered by
      // its warmed timestamped PCM history, so starting from session.position
      // can reject the first command before any scratch PCM is rendered.
      // Use the exact sink-clock cursor, as the manual platter path does.
      final initialAnchor = await release.getDjScratchCursor(
        deckId: deckId,
        expectedMediaId: mediaId,
      );
      if (initialAnchor == null || initialAnchor.isNegative || !current()) {
        throw StateError('The audible PCM scratch anchor was unavailable.');
      }

      await scratch.setDjScratchControl(
        deckId: deckId,
        expectedMediaId: mediaId,
        active: true,
        velocity: -1.65,
        anchor: initialAnchor,
      );
      scratchStarted = true;
      await Future<void>.delayed(const Duration(milliseconds: 115));
      if (!current()) return;

      Future<Duration?> readCursor() async {
        for (var attempt = 0; attempt < 4; attempt++) {
          final cursor = await release.getDjScratchCursor(
            deckId: deckId,
            expectedMediaId: mediaId,
          );
          if (cursor != null) return cursor;
          await Future<void>.delayed(const Duration(milliseconds: 24));
        }
        return null;
      }

      final reverseCursor = await readCursor();
      if (reverseCursor == null || !current()) {
        throw StateError('The native PCM scratch cursor was not established.');
      }
      await scratch.setDjScratchControl(
        deckId: deckId,
        expectedMediaId: mediaId,
        active: true,
        velocity: 1.45,
        anchor: reverseCursor,
      );
      await Future<void>.delayed(const Duration(milliseconds: 72));
      if (!current()) return;

      final releaseCursor = await readCursor();
      if (releaseCursor == null || !current()) {
        throw StateError('The native PCM scratch release cursor was unavailable.');
      }
      await scratch.setDjScratchControl(
        deckId: deckId,
        expectedMediaId: mediaId,
        active: false,
        velocity: 1.0,
        anchor: releaseCursor,
      );
      await Future<void>.delayed(const Duration(milliseconds: 36));
      if (!current()) return;

      // Media3 is silenced only after the bounded post-DSP tail is transferred
      // and drained by the native route-verified AudioTrack handoff.
      await release.transferDjScratchReleaseTail(
        deckId: deckId,
        expectedMediaId: mediaId,
      );
      if (!current()) return;
      await release.requestDjScratchRelease(
        deckId: deckId,
        expectedMediaId: mediaId,
        cursor: releaseCursor,
      );
      // Do not let the automatic crossfade take gain ownership while the
      // scratch AudioTrack is still being aligned and crossfaded back to Media3.
      var releaseCompleted = false;
      for (var attempt = 0; attempt < 100; attempt++) {
        if (!current()) return;
        final inFlight = await release.isDjScratchReleaseInFlight(
          deckId: deckId,
          expectedMediaId: mediaId,
        );
        if (!inFlight) {
          releaseCompleted = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      if (!releaseCompleted) {
        throw TimeoutException('Native scratch release did not complete before the transition.');
      }
      handedOff = true;
      captureStarted = false;
    } catch (error) {
      debugPrint('DjSfxRack native PCM scratch: $error');
    } finally {
      if (!handedOff && captureStarted) {
        try {
          if (scratchStarted) {
            await scratch.setDjScratchControl(
              deckId: deckId,
              expectedMediaId: mediaId,
              active: false,
              velocity: 1.0,
              anchor: session.position,
            );
          }
        } catch (_) {}
        try {
          await release.abortDjScratchReleaseCapture();
        } catch (_) {}
      }
      if (generation == _scratchGeneration) _scratchActionRunning = false;
    }
  }

  Future<void> _applyRealtimeFxAt(
    double t,
    double score,
    PlaybackEngineSession session, {
    bool Function()? isCurrent,
  }) async {
    bool current() => isCurrent?.call() ?? true;
    final deckId = _automaticFxDeckId;
    final mediaId = _automaticFxMediaId;
    if (!current() || deckId == null || mediaId == null ||
        session is! PlaybackDjDeckSession) return;
    final djDeckSession = session as PlaybackDjDeckSession;
    final x = t.clamp(0.0, 1.0);
    final env = _envelope(t);
    final energyScale = score >= 0.85 ? 0.7 : (score >= 0.7 ? 0.85 : 1.0);
    final preset = activePreset;
    final mode = switch (preset) {
      DjSfxPreset.echo || DjSfxPreset.dryEcho => 1,
      DjSfxPreset.flanger => 2,
      DjSfxPreset.phaser => 3,
      _ => 0,
    };
    if (mode == 0) {
      await djDeckSession.clearAutomaticDjFx(deckId: deckId, expectedMediaId: mediaId);
      return;
    }
    final wetBase = switch (preset) {
      DjSfxPreset.dryEcho => 0.24,
      DjSfxPreset.flanger => 0.34,
      DjSfxPreset.phaser => 0.30,
      _ => 0.46,
    };
    final wet = (wetBase * env * energyScale).clamp(0.0, 0.62);
    final feedback = switch (preset) {
      DjSfxPreset.echo => 0.34,
      DjSfxPreset.dryEcho => 0.20,
      DjSfxPreset.flanger => 0.22,
      _ => 0.08,
    };
    final delayMs = switch (preset) {
      DjSfxPreset.flanger => 8.0,
      DjSfxPreset.phaser => 40.0,
      _ => _musicalSliceMs(_musicalAnchor(session.position.inMilliseconds))
          .toDouble().clamp(90.0, 600.0),
    };
    final rateHz = preset == DjSfxPreset.flanger ? 0.32 + x * 0.55 : 0.18 + x * 0.28;
    await djDeckSession.setAutomaticDjFx(
      deckId: deckId,
      expectedMediaId: mediaId,
      mode: mode,
      wet: wet,
      feedback: feedback,
      delayMs: delayMs,
      rateHz: rateHz,
    );
  }

  /// Applies the same transition filter to a logical Media3 deck. The
  /// native DSP registry composes this temporary response with the saved EQ,
  /// so this path never snapshots or overwrites persistent equalizer gains.
  Future<void> _applyDeckEqAt(
    PlaybackEngineSession session,
    String deck,
    double t, {
    bool Function()? isCurrent,
  }) async {
    bool current() => isCurrent?.call() ?? true;
    if (!current() || activePreset == null) return;
    final n = 31;
    final x = t.clamp(0.0, 1.0);
    final env = _envelope(t);
    final centers = List<double>.generate(
      n,
      (i) => 20.0 * math.pow(1000.0, i / (n - 1)).toDouble(),
      growable: false,
    );
    final gains = List<double>.generate(n, (i) {
      final fraction = i / (n - 1);
      final gain = switch (activePreset!) {
        DjSfxPreset.filterOpen => -6.0 * (1.0 - x) * fraction,
        DjSfxPreset.filterClose => -5.5 * (1.0 - x) * (1.0 - fraction),
        _ => 0.0,
      };
      return (gain * env).clamp(-12.0, 12.0).toDouble();
    }, growable: false);
    if (!current()) return;
    await session.setDeckEqOverlay(
      deck: deck,
      centersHz: centers,
      gainsDb: gains,
    );
  }

  String get presetName => activePreset?.name ?? 'none';
}

// Local helper — avoid importing dart:async only for unawaited in some SDK configs.
void unawaited(Future<void> f) {
  f.catchError((_) {});
}
