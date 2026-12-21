import 'dart:math' as math;

import '../dj_engine/core/dj_types.dart';
import '../models/dj_sfx_asset_catalog.dart';

/// Controls the character and variety of Automatic DJ's catalogue sound effects.
/// This is deliberately independent of the transition aggressiveness setting.
enum DjSfxPersonality { balanced, explore, party, calm, surprise }

extension DjSfxPersonalityX on DjSfxPersonality {
  String get id => name;

  String get label => switch (this) {
        DjSfxPersonality.balanced => 'Balanced',
        DjSfxPersonality.explore => 'Explore',
        DjSfxPersonality.party => 'Party',
        DjSfxPersonality.calm => 'Calm',
        DjSfxPersonality.surprise => 'Surprise',
      };

  String get description => switch (this) {
        DjSfxPersonality.balanced =>
          'Context-aware effects with a measured mix of energy and restraint.',
        DjSfxPersonality.explore =>
          'Explore the full DJ catalogue and rotate through different sound families.',
        DjSfxPersonality.party =>
          'Lean toward energetic impacts, risers and celebratory sounds when the music supports them.',
        DjSfxPersonality.calm =>
          'Prefer soft textures and gentle movement; avoid harsh or oversized effects.',
        DjSfxPersonality.surprise =>
          'Choose less predictable sounds while respecting transition timing and energy.',
      };

  static DjSfxPersonality fromId(String? raw) {
    for (final value in DjSfxPersonality.values) {
      if (value.id == raw) return value;
    }
    return DjSfxPersonality.balanced;
  }
}

/// Testable catalogue selector. It only considers assets explicitly marked for
/// DJ use; UI and branding sounds can never enter Automatic DJ's candidate pool.
class DjSfxSelectionPolicy {
  const DjSfxSelectionPolicy();

  double playProbability({
    required DjSfxPersonality personality,
    required double energyScore,
    required DjTransitionKind? transitionKind,
    DjSection? section,
  }) {
    final energy = energyScore.isFinite
        ? energyScore.clamp(0.0, 1.0).toDouble()
        : 0.5;
    final context = switch (transitionKind) {
      DjTransitionKind.breakdownDrop => 0.78,
      DjTransitionKind.energyBridge => 0.68,
      DjTransitionKind.outroIntro => 0.48,
      DjTransitionKind.phraseBlend => 0.42,
      DjTransitionKind.beatBlend => 0.32,
      DjTransitionKind.safeCrossfade => 0.16,
      null => 0.30,
    };
    final energyFactor = 0.72 + energy * 0.45;
    final personalityFactor = switch (personality) {
      DjSfxPersonality.balanced => 0.82,
      DjSfxPersonality.explore => 1.0,
      DjSfxPersonality.party => energy >= 0.58 ? 1.12 : 0.58,
      DjSfxPersonality.calm => 0.58,
      DjSfxPersonality.surprise => 0.96,
    };
    final likelyVocalSection = section != null &&
        section.confidence >= 0.5 &&
        const {DjSectionType.verse, DjSectionType.preChorus, DjSectionType.chorus, DjSectionType.bridge}
            .contains(section.type);
    final sectionFactor = likelyVocalSection ? 0.2 : 1.0;
    return (context * energyFactor * personalityFactor * sectionFactor)
        .clamp(0.0, 0.88)
        .toDouble();
  }

  DjSfxAsset? select({
    required List<DjSfxAsset> assets,
    required DjSfxPersonality personality,
    required double energyScore,
    required DjTransitionKind? transitionKind,
    DjSection? section,
    required math.Random random,
    Set<String> recentAssetIds = const <String>{},
    Set<String> recentCategories = const <String>{},
    String? previousCategory,
    bool allowSkip = true,
  }) {
    if (allowSkip &&
        random.nextDouble() >=
            playProbability(
              personality: personality,
              energyScore: energyScore,
              transitionKind: transitionKind,
              section: section,
            )) {
      return null;
    }

    var candidates = assets.where((asset) => asset.isMixEffect).toList();
    if (candidates.isEmpty) return null;

    final energy = energyScore.isFinite
        ? energyScore.clamp(0.0, 1.0).toDouble()
        : 0.5;

    if (personality == DjSfxPersonality.calm) {
      final gentle = candidates.where(_isGentle).toList();
      if (gentle.isNotEmpty) candidates = gentle;
    } else if (personality == DjSfxPersonality.party && energy >= 0.58) {
      final energetic = candidates.where(_isEnergetic).toList();
      if (energetic.isNotEmpty) candidates = energetic;
    }

    // Explore and Surprise prioritize category variety over asset-level
    // repetition. Avoid the recent category window first, then fall back to
    // any category other than the immediately previous one when the catalogue
    // is small or every category has recently appeared.
    if (personality == DjSfxPersonality.explore ||
        personality == DjSfxPersonality.surprise) {
      final freshCategories = candidates
          .where((asset) => !recentCategories.contains(asset.category))
          .toList();
      if (freshCategories.isNotEmpty) {
        candidates = freshCategories;
      } else {
        final otherCategories = candidates
            .where((asset) => asset.category != previousCategory)
            .toList();
        if (otherCategories.isNotEmpty) candidates = otherCategories;
      }
    }

    // Within the chosen category pool, avoid recently used assets whenever
    // another verified asset is available.
    final unused = candidates
        .where((asset) => !recentAssetIds.contains(asset.id))
        .toList();
    if (unused.isNotEmpty) candidates = unused;

    final weights = <DjSfxAsset, int>{
      for (final asset in candidates)
        asset: _weight(
          asset: asset,
          personality: personality,
          energy: energy,
          transitionKind: transitionKind,
        ),
    };
    final total = weights.values.fold<int>(0, (sum, weight) => sum + weight);
    if (total <= 0) return candidates[random.nextInt(candidates.length)];
    var roll = random.nextInt(total);
    for (final entry in weights.entries) {
      roll -= entry.value;
      if (roll < 0) return entry.key;
    }
    return candidates.last;
  }

  bool _isGentle(DjSfxAsset asset) {
    final id = asset.id;
    final category = asset.category;
    if (const {'booms-and-bass', 'cinematic-hits', 'celebration'}.contains(category)) {
      return false;
    }
    if (RegExp(r'(^|[-_])(hard|strong|massive|big|heavy|fireworks|applause|glitch|hacker|breach|corrupt|interference|static|scramble|denied|failure)([-_]|$)')
        .hasMatch(id)) {
      return false;
    }
    return true;
  }

  bool _isEnergetic(DjSfxAsset asset) {
    return const {
      'booms-and-bass',
      'celebration',
      'cinematic-hits',
      'impacts',
      'risers-and-fallers',
    }.contains(asset.category);
  }

  int _weight({
    required DjSfxAsset asset,
    required DjSfxPersonality personality,
    required double energy,
    required DjTransitionKind? transitionKind,
  }) {
    var weight = 3;
    final energetic = _isEnergetic(asset);
    switch (personality) {
      case DjSfxPersonality.balanced:
        if (energetic) weight += energy >= 0.72 ? 2 : -1;
        if (asset.category == 'whooshes' ||
            asset.category == 'shimmers' ||
            asset.category == 'swishes-and-zips') {
          weight += 2;
        }
      case DjSfxPersonality.explore:
        weight += 1;
      case DjSfxPersonality.party:
        weight += energetic ? 6 : -1;
        if (energy < 0.58 && energetic) weight = 1;
      case DjSfxPersonality.calm:
        weight += _isGentle(asset) ? 5 : -2;
      case DjSfxPersonality.surprise:
        weight += 2;
    }
    if (transitionKind == DjTransitionKind.breakdownDrop && energetic) {
      weight += 2;
    }
    if (asset.id.contains('soft') || asset.id.contains('subtle')) weight += 2;
    if (asset.id.contains('hard') || asset.id.contains('strong')) weight = weight > 3 ? weight - 2 : 1;
    return weight.clamp(1, 12).toInt();
  }
}
