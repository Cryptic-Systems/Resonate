import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/dj_sfx_asset_catalog.dart';
import 'package:resonate/services/dj_sfx_selection_policy.dart';

DjSfxAsset asset(String id, String category, {String usage = 'dj'}) =>
    DjSfxAsset(
      id: id,
      name: id,
      category: category,
      usage: usage,
      path: 'assets/sfx/catalog/$category/$id.wav',
      sha256: 'a' * 64,
      sizeBytes: 1000,
      durationMs: 500,
      sampleRate: 48000,
      channels: 2,
      bitsPerSample: 24,
    );

void main() {
  const policy = DjSfxSelectionPolicy();
  final catalogue = <DjSfxAsset>[
    asset('whooshes-whoosh-soft', 'whooshes'),
    asset('shimmers-shimmer-soft', 'shimmers'),
    asset('impacts-impact-heavy', 'impacts'),
    asset('celebration-confetti', 'celebration'),
    asset('interface-click-soft', 'interface', usage: 'ui'),
  ];

  group('DJ SFX personality', () {
    test('unknown and missing saved values safely default to Balanced', () {
      expect(DjSfxPersonalityX.fromId(null), DjSfxPersonality.balanced);
      expect(DjSfxPersonalityX.fromId('future-value'), DjSfxPersonality.balanced);
      expect(DjSfxPersonalityX.fromId('party'), DjSfxPersonality.party);
    });

    test('likely vocal sections strongly reduce automatic SFX frequency', () {
      final withoutSection = policy.playProbability(
        personality: DjSfxPersonality.explore,
        energyScore: 0.8,
        transitionKind: DjTransitionKind.energyBridge,
      );
      final likelyVocal = policy.playProbability(
        personality: DjSfxPersonality.explore,
        energyScore: 0.8,
        transitionKind: DjTransitionKind.energyBridge,
        section: const DjSection(
          type: DjSectionType.chorus,
          startMs: 0,
          endMs: 8000,
          confidence: 0.9,
          energy: 0.8,
        ),
      );
      expect(likelyVocal, lessThan(withoutSection * 0.25));
    });

    test('personality changes play frequency without forcing an effect', () {
      final calm = policy.playProbability(
        personality: DjSfxPersonality.calm,
        energyScore: 0.8,
        transitionKind: DjTransitionKind.energyBridge,
      );
      final party = policy.playProbability(
        personality: DjSfxPersonality.party,
        energyScore: 0.8,
        transitionKind: DjTransitionKind.energyBridge,
      );
      final safe = policy.playProbability(
        personality: DjSfxPersonality.explore,
        energyScore: 0.5,
        transitionKind: DjTransitionKind.safeCrossfade,
      );

      expect(party, greaterThan(calm));
      expect(safe, lessThan(0.2));
      expect(calm, lessThan(1.0));
    });

    test('Automatic DJ never selects UI or branding catalogue assets', () {
      final selected = policy.select(
        assets: catalogue,
        personality: DjSfxPersonality.explore,
        energyScore: 0.8,
        transitionKind: DjTransitionKind.energyBridge,
        random: math.Random(1),
        allowSkip: false,
      );

      expect(selected, isNotNull);
      expect(selected!.usage, 'dj');
    });

    test('Calm prefers gentle categories and excludes oversized impact families', () {
      for (var seed = 0; seed < 20; seed++) {
        final selected = policy.select(
          assets: catalogue,
          personality: DjSfxPersonality.calm,
          energyScore: 0.8,
          transitionKind: DjTransitionKind.energyBridge,
          random: math.Random(seed),
          allowSkip: false,
        );
        expect(selected, isNotNull);
        expect({'whooshes', 'shimmers'}, contains(selected!.category));
      }
    });

    test('Party favours energetic catalogue families when energy is high', () {
      for (var seed = 0; seed < 20; seed++) {
        final selected = policy.select(
          assets: catalogue,
          personality: DjSfxPersonality.party,
          energyScore: 0.9,
          transitionKind: DjTransitionKind.breakdownDrop,
          random: math.Random(seed),
          allowSkip: false,
        );
        expect(selected, isNotNull);
        expect({'impacts', 'celebration'}, contains(selected!.category));
      }
    });

    test('Explore rotates away from the previous category when alternatives exist', () {
      final selected = policy.select(
        assets: catalogue,
        personality: DjSfxPersonality.explore,
        energyScore: 0.5,
        transitionKind: DjTransitionKind.phraseBlend,
        random: math.Random(3),
        previousCategory: 'whooshes',
        allowSkip: false,
      );

      expect(selected, isNotNull);
      expect(selected!.category, isNot('whooshes'));
    });

    test('Explore prioritizes a fresh category over a recently used asset', () {
      final selected = policy.select(
        assets: catalogue,
        personality: DjSfxPersonality.explore,
        energyScore: 0.5,
        transitionKind: DjTransitionKind.phraseBlend,
        random: math.Random(9),
        recentAssetIds: {'celebration-confetti'},
        recentCategories: {'whooshes', 'shimmers', 'impacts'},
        previousCategory: 'impacts',
        allowSkip: false,
      );

      // Category variety wins when every fresh-category asset has appeared
      // recently; asset repetition is preferable to getting stuck in one family.
      expect(selected, isNotNull);
      expect(selected!.category, 'celebration');
    });

    test('selector avoids recently used assets when alternatives exist', () {
      final selected = policy.select(
        assets: catalogue,
        personality: DjSfxPersonality.surprise,
        energyScore: 0.8,
        transitionKind: DjTransitionKind.breakdownDrop,
        random: math.Random(4),
        recentAssetIds: {'whooshes-whoosh-soft', 'shimmers-shimmer-soft'},
        allowSkip: false,
      );

      expect(selected, isNotNull);
      expect(
        {'whooshes-whoosh-soft', 'shimmers-shimmer-soft'},
        isNot(contains(selected!.id)),
      );
    });

    test('empty DJ catalogue fails closed', () {
      expect(
        policy.select(
          assets: catalogue.where((item) => item.usage != 'dj').toList(),
          personality: DjSfxPersonality.explore,
          energyScore: 0.8,
          transitionKind: DjTransitionKind.energyBridge,
          random: math.Random(1),
          allowSkip: false,
        ),
        isNull,
      );
    });
  });
}
