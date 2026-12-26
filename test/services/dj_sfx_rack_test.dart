import 'dart:math' show Random;

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_policy.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/services/dj_sfx_rack.dart';
import 'package:resonate/services/dj_sfx_selection_policy.dart';
import 'package:resonate/services/playback_engine_session.dart';
import 'package:resonate/services/playback_backend.dart';

const safePool = <DjSfxPreset>{
  DjSfxPreset.tightGlue,
  DjSfxPreset.dryEcho,
  DjSfxPreset.echo,
  DjSfxPreset.filterOpen,
  DjSfxPreset.filterClose,
};

void main() {
  test('auxiliary SFX ducks under the incoming rise without muting long catalogue tails', () {
    expect(djSfxAuxiliaryDuckForProgress(0), 1.0);
    expect(djSfxAuxiliaryDuckForProgress(1.0), closeTo(0.15, 0.0001));
    expect(djSfxAuxiliaryDuckForProgress(1.6), closeTo(0.15, 0.0001));
    expect(djSfxAuxiliaryDuckForProgress(4.0), closeTo(0.15, 0.0001));
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  Future<DjSfxPreset> selectPreset(DjSfxRack rack, {required DjSfxPreset preferred, required DjAggressiveness aggressiveness}) async {
    await rack.engage(energyScore: 0.5, preset: preferred, aggressiveness: aggressiveness);
    final selected = rack.activePreset!;
    await rack.restore();
    return selected;
  }

  group('DJ one-shot sample gain', () {
    test('uses a conservative base gain and reduces it for higher energy', () {
      expect(djSfxOneShotVolumeForEnergy(0.2), 0.12);
      expect(djSfxOneShotVolumeForEnergy(0.7), 0.10);
      expect(djSfxOneShotVolumeForEnergy(0.9), 0.08);
    });

    test('normalizes out-of-range and non-finite energy scores', () {
      expect(djSfxOneShotVolumeForEnergy(double.nan), 0.12);
      expect(djSfxOneShotVolumeForEnergy(double.infinity), 0.12);
      expect(djSfxOneShotVolumeForEnergy(-1), 0.12);
      expect(djSfxOneShotVolumeForEnergy(2), 0.08);
    });
  });

  group('DjSfxRack Media3 deck overlays', () {
    test('automatic DJ plays a verified asset selected from the full catalogue', () async {
      final rack = DjSfxRack(random: _SequenceRandom())
        ..personality = DjSfxPersonality.explore;
      final session = _RecordingDeckOverlaySession();

      await rack.engage(
        energyScore: 0.9,
        transitionKind: DjTransitionKind.energyBridge,
        aggressiveness: DjAggressiveness.balanced,
        playbackSession: session,
      );

      expect(rack.lastSfxOutcome, 'accepted_by_backend');
      expect(rack.lastSelectedCatalogAssetId, isNotNull);
      expect(
        session.auxiliaryCalls.any(
          (call) => call.startsWith('play:asset:///flutter_assets/assets/sfx/catalog/'),
        ),
        isTrue,
        reason: 'Automatic catalogue selection must reach the verified Media3 auxiliary playback path.',
      );

      await rack.restore();
    });

    test('surfaces auxiliary playback rejection instead of reporting a silent success', () async {
      final rack = DjSfxRack(random: _SequenceRandom())
        ..personality = DjSfxPersonality.explore;
      final session = _RecordingDeckOverlaySession()..throwOnAuxiliaryPlay = true;

      await rack.engage(
        energyScore: 0.9,
        transitionKind: DjTransitionKind.energyBridge,
        aggressiveness: DjAggressiveness.balanced,
        playbackSession: session,
      );

      expect(rack.lastSfxOutcome, 'failed');
      expect(rack.lastSfxError, contains('auxiliary playback rejected'));
      expect(session.auxiliaryCalls, hasLength(1));
      await rack.restore();
    });

    test('restore invalidates a delayed SFX before it can engage', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession();

      // Keep the scheduling future in flight: awaiting engageDelayed here
      // would wait out the delay and engage the effect before restore runs.
      final scheduled = rack.engageDelayed(
        delay: const Duration(milliseconds: 40),
        energyScore: 0.5,
        preset: DjSfxPreset.filterOpen,
        playbackSession: session,
      );
      await rack.restore();
      await scheduled;
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(rack.engaged, isFalse);
      expect(rack.activePreset, isNull);
      expect(session.setCalls, isEmpty,
          reason: 'A cancelled delayed SFX must not touch either deck');
    });

    test('routes transition EQ through both Media3 decks and clears on restore', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession();

      await rack.engage(
        energyScore: 0.5,
        preset: DjSfxPreset.filterOpen,
        playbackSession: session,
      );
      expect(session.setCalls.map((call) => call.deck), ['active', 'standby']);
      expect(session.setCalls.first.centersHz, hasLength(31));
      expect(
        session.setCalls.first.centersHz,
        orderedEquals(session.setCalls.first.centersHz.toList()..sort()),
      );

      await rack.tick(0.5);
      expect(session.setCalls.last.deck, 'standby');
      expect(session.setCalls.last.gainsDb.first, closeTo(0.0, 1e-9));
      expect(session.setCalls.last.gainsDb.last, closeTo(-3.0, 1e-9));

      await rack.restore();
      expect(session.clearCalls, ['active', 'standby']);
    });

    test('clears standby overlay even when active overlay cleanup fails', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession()
        ..throwOnClearDeck = 'active';

      await rack.engage(
        energyScore: 0.5,
        preset: DjSfxPreset.filterOpen,
        playbackSession: session,
      );
      await rack.restore();

      expect(session.clearCalls, ['active', 'standby']);
      expect(rack.engaged, isFalse);
      expect(rack.activePreset, isNull);
    });

    test('routes auxiliary samples and track automation through Media3 session capabilities', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession();
      final legacyOnlyPresets = <DjSfxPreset>[
        DjSfxPreset.airHorn,
        DjSfxPreset.gunshot,
        DjSfxPreset.vinylScratch,
        DjSfxPreset.rewind,
        DjSfxPreset.whoosh,
        DjSfxPreset.impact,
        DjSfxPreset.stutter,
        DjSfxPreset.beatRepeat,
        DjSfxPreset.retrigger,
        DjSfxPreset.brake,
        DjSfxPreset.echo,
        DjSfxPreset.dryEcho,
        DjSfxPreset.repeat,
        DjSfxPreset.repeatRestart,
      ];

      for (final requested in legacyOnlyPresets) {
        session.setCalls.clear();
        session.clearCalls.clear();
        await rack.engage(
          energyScore: 0.5,
          preset: requested,
          playbackSession: session,
        );

        expect(
          rack.activePreset,
          requested,
          reason: '$requested should remain available through the Media3 session contract',
        );
        if (requested == DjSfxPreset.filterOpen || requested == DjSfxPreset.filterClose) {
          expect(session.setCalls.map((call) => call.deck), ['active', 'standby']);
        } else {
          expect(session.setCalls, isEmpty);
        }
        await rack.restore();
        if (requested == DjSfxPreset.filterOpen || requested == DjSfxPreset.filterClose) {
          expect(session.clearCalls, ['active', 'standby']);
        } else {
          expect(session.clearCalls, isEmpty);
        }
      }
    });

    test('plays an explicit legacy SFX preset only after its catalogue bytes verify', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession();

      await rack.engage(
        energyScore: 0.5,
        preset: DjSfxPreset.whoosh,
        playbackSession: session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(rack.activePreset, DjSfxPreset.whoosh);
      expect(
        session.auxiliaryCalls,
        hasLength(1),
        reason: 'A bundled legacy preset must pass catalogue SHA-256 and length verification before Media3 playback.',
      );
      expect(
        session.auxiliaryCalls.single,
        startsWith('play:asset:///flutter_assets/assets/sfx/catalog/whooshes/'),
      );

      await rack.restore();
      expect(session.auxiliaryCalls.last, 'stop');
      expect(rack.engaged, isFalse);
    });

    test('cancels Media3 brake automation and restores the captured playback rate', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession();

      await rack.engage(
        energyScore: 0.8,
        preset: DjSfxPreset.brake,
        playbackSession: session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await rack.restore();

      expect(session.speedCalls, isNotEmpty);
      expect(session.speedCalls.any((speed) => speed < 1.25), isTrue);
      expect(session.speedCalls.last, 1.25);
      expect(rack.engaged, isFalse);
    });

    test('automatic scratch uses the real PCM cursor and guarded release handoff', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingPcmScratchSession();

      await rack.engage(
        energyScore: 0.95,
        transitionKind: DjTransitionKind.energyBridge,
        aggressiveness: DjAggressiveness.musical,
        playbackSession: session,
        physicalDeckId: 'A',
        expectedMediaId: 'outgoing-track',
      );

      expect(rack.activePreset, DjSfxPreset.scratch);
      expect(session.seekCalls, isEmpty);
      expect(session.speedCalls, isEmpty);
      expect(session.scratchCommands, hasLength(3));
      expect(session.scratchCommands[0].$1, isTrue);
      expect(session.scratchCommands[0].$2, -1.65);
      // The first command must use the audible sink cursor (19.8s), not the
      // decoder-ahead session.position (20s).
      expect(session.scratchCommands[0].$3, const Duration(milliseconds: 19800));
      expect(session.scratchCommands[1].$1, isTrue);
      expect(session.scratchCommands[1].$2, 1.45);
      expect(session.scratchCommands[2].$1, isFalse);
      expect(session.releaseEvents.first, 'begin');
      expect(session.releaseEvents[1], 'transfer');
      expect(session.releaseEvents[2], startsWith('release:'));
      await rack.restore();
    });

    test('does not approximate Media3 scratch with track seeks when PCM capability is unavailable', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession();

      await rack.engage(
        energyScore: 0.8,
        preset: DjSfxPreset.scratch,
        playbackSession: session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await rack.restore();

      expect(session.seekCalls, isEmpty);
      expect(session.speedCalls, isEmpty);
    });

    test('does not enqueue seek-based scratch steps on a backend without PCM scratch', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession();

      await rack.engage(
        energyScore: 0.8,
        preset: DjSfxPreset.scratch,
        playbackSession: session,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await rack.cancelTrackAutomation();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(session.seekCalls, isEmpty);
      expect(session.speedCalls, isEmpty);
      await rack.restore();
    });

    test('cancels every Media3 track-manipulation preset without stale commands', () async {
      const presets = <DjSfxPreset>[
        DjSfxPreset.brake,
        DjSfxPreset.vinylStop,
        DjSfxPreset.stutter,
        DjSfxPreset.beatRepeat,
        DjSfxPreset.retrigger,
        DjSfxPreset.repeat,
        DjSfxPreset.repeatRestart,
      ];

      for (final preset in presets) {
        final rack = DjSfxRack(random: _SequenceRandom());
        final session = _RecordingDeckOverlaySession();
        await rack.engage(
          energyScore: 0.8,
          preset: preset,
          playbackSession: session,
        );
        await Future<void>.delayed(const Duration(milliseconds: 15));
        final seeksAtCancellation = session.seekCalls.length;
        final ratesAtCancellation = session.speedCalls.length;

        await rack.cancelTrackAutomation();
        final restoredRateCount = session.speedCalls.length;
        await Future<void>.delayed(const Duration(milliseconds: 60));

        expect(session.seekCalls, hasLength(seeksAtCancellation), reason: '$preset issued a stale seek after cancellation');
        expect(session.speedCalls, hasLength(restoredRateCount), reason: '$preset issued a stale rate change after cancellation');
        expect(session.speedCalls.last, 1.25, reason: '$preset did not restore the captured playback rate');
        expect(restoredRateCount, greaterThanOrEqualTo(ratesAtCancellation));
        await rack.restore();
      }
    });

    test('retains the engaged Media3 session for tick and restore', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final session = _RecordingDeckOverlaySession();

      await rack.engage(
        energyScore: 0.5,
        preset: DjSfxPreset.filterClose,
        playbackSession: session,
      );
      final callsAfterEngage = session.setCalls.length;

      await rack.tick(0.4);
      expect(session.setCalls.length, callsAfterEngage + 2);
      expect(session.setCalls.last.deck, 'standby');

      await rack.restore();
      expect(session.clearCalls, ['active', 'standby']);
    });

    test('restores the previous session before engaging a replacement session', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final previous = _RecordingDeckOverlaySession();
      final replacement = _RecordingDeckOverlaySession();

      await rack.engage(
        energyScore: 0.5,
        preset: DjSfxPreset.filterOpen,
        playbackSession: previous,
      );
      await rack.engage(
        energyScore: 0.5,
        preset: DjSfxPreset.filterClose,
        playbackSession: replacement,
      );

      expect(previous.clearCalls, ['active', 'standby']);
      expect(replacement.setCalls.map((call) => call.deck), ['active', 'standby']);

      await rack.restore();
      expect(replacement.clearCalls, ['active', 'standby']);
    });

  });

  group('DjSfxRack usage fairness', () {
    test('rotates after two uses and exhausts the eligible pool fairly', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      final counts = <DjSfxPreset, int>{};
      for (var i = 0; i < 10; i++) {
        final selected = await selectPreset(rack, preferred: DjSfxPreset.tightGlue, aggressiveness: DjAggressiveness.safe);
        counts[selected] = (counts[selected] ?? 0) + 1;
        expect(counts[selected], lessThanOrEqualTo(2), reason: 'Effect $selected exceeded its two-use allowance at pick $i');
      }
      expect(counts.keys.toSet(), containsAll(safePool));
      expect(counts.values, everyElement(2));
      expect(await selectPreset(rack, preferred: DjSfxPreset.tightGlue, aggressiveness: DjAggressiveness.safe), DjSfxPreset.tightGlue);
    });

    test('safe aggressiveness never selects outside its eligible pool', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      for (var i = 0; i < 12; i++) {
        await rack.engage(energyScore: 0.5, transitionKind: DjTransitionKind.safeCrossfade, aggressiveness: DjAggressiveness.safe);
        expect(safePool, contains(rack.activePreset));
        await rack.restore();
      }
    });

    test('repeat and repeat-restart requests use non-seeking SFX instead', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      for (final requested in <DjSfxPreset>[
        DjSfxPreset.repeat,
        DjSfxPreset.repeatRestart,
      ]) {
        await rack.engage(
          energyScore: 0.5,
          preset: requested,
          aggressiveness: DjAggressiveness.balanced,
        );
        expect(
          rack.activePreset,
          isNot(anyOf(DjSfxPreset.repeat, DjSfxPreset.repeatRestart)),
          reason: '$requested must not seek/restart the outgoing track during a fade',
        );
        await rack.restore();
      }
    });

    test('automatic musical effects never substitute recorded or seek-based scratch audio', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      const kinds = <DjTransitionKind>[
        DjTransitionKind.outroIntro,
        DjTransitionKind.phraseBlend,
        DjTransitionKind.breakdownDrop,
        DjTransitionKind.beatBlend,
        DjTransitionKind.energyBridge,
        DjTransitionKind.safeCrossfade,
      ];

      for (final kind in kinds) {
        for (var i = 0; i < 8; i++) {
          await rack.engage(
            energyScore: 0.9,
            transitionKind: kind,
            aggressiveness: DjAggressiveness.musical,
          );
          expect(
            rack.activePreset,
            isNot(anyOf(DjSfxPreset.scratch, DjSfxPreset.vinylScratch)),
            reason: '$kind must not use a scratch recording or seek approximation',
          );
          await rack.restore();
        }
      }
    });

    test('phrase blends never choose repeat/restart SFX in musical mode', () async {
      final rack = DjSfxRack(random: _SequenceRandom());
      for (var i = 0; i < 20; i++) {
        await rack.engage(
          energyScore: 0.5,
          transitionKind: DjTransitionKind.phraseBlend,
          aggressiveness: DjAggressiveness.musical,
        );
        expect(
          rack.activePreset,
          isNot(anyOf(DjSfxPreset.repeat, DjSfxPreset.repeatRestart)),
          reason: 'phrase blend $i must use a non-seeking effect',
        );
        await rack.restore();
      }
    });
  });
}

class _SequenceRandom implements Random {
  int _next = 0;
  @override
  int nextInt(int max) => (_next++ % max);
  @override
  bool nextBool() => nextInt(2) == 0;
  @override
  double nextDouble() => nextInt(1000) / 1000;
}

class _DeckOverlayCall {
  _DeckOverlayCall(this.deck, this.centersHz, this.gainsDb);
  final String deck;
  final List<double> centersHz;
  final List<double> gainsDb;
}

class _RecordingPcmScratchSession extends _RecordingDeckOverlaySession
    implements PlaybackDjDeckSession, PlaybackDjScratchReadinessSession,
        PlaybackDjScratchSession, PlaybackDjScratchReleaseSession {
  final List<(bool, double, Duration)> scratchCommands = [];
  final List<String> releaseEvents = [];
  int cursorReads = 0;
  int releasePolls = 0;
  bool ready = true;

  @override
  Future<bool> isDjScratchControlReady({
    required String deckId,
    required String expectedMediaId,
  }) async => ready;

  @override
  Future<void> setDjScratchControl({
    required String deckId,
    required String expectedMediaId,
    required bool active,
    required double velocity,
    required Duration anchor,
  }) async {
    scratchCommands.add((active, velocity, anchor));
  }

  @override
  Future<bool> isDjScratchReleaseInFlight({
    required String deckId,
    required String expectedMediaId,
  }) async => releasePolls++ == 0;

  @override
  Future<Duration?> getDjScratchCursor({
    required String deckId,
    required String expectedMediaId,
  }) async {
    cursorReads++;
    return Duration(milliseconds: 19700 + cursorReads * 100);
  }

  @override
  Future<void> beginDjScratchReleaseCapture({
    required String deckId,
    required String expectedMediaId,
  }) async { releaseEvents.add('begin'); }

  @override
  Future<void> transferDjScratchReleaseTail({
    required String deckId,
    required String expectedMediaId,
  }) async { releaseEvents.add('transfer'); }

  @override
  Future<void> requestDjScratchRelease({
    required String deckId,
    required String expectedMediaId,
    required Duration cursor,
  }) async { releaseEvents.add('release:' + cursor.inMilliseconds.toString()); }

  @override
  Future<void> abortDjScratchReleaseCapture() async { releaseEvents.add('abort'); }

  @override
  Future<void> setAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
    required int mode,
    required double wet,
    required double feedback,
    required double delayMs,
    required double rateHz,
  }) async {}

  @override
  Future<void> clearAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
  }) async {}
}

class _RecordingDeckOverlaySession implements PlaybackEngineSession, PlaybackAuxiliaryEffectsBackend {
  final List<_DeckOverlayCall> setCalls = <_DeckOverlayCall>[];
  final List<String> clearCalls = <String>[];
  final List<Duration> seekCalls = <Duration>[];
  final List<double> speedCalls = <double>[];
  final List<String> auxiliaryCalls = <String>[];
  String? throwOnClearDeck;
  bool throwOnAuxiliaryPlay = false;

  @override
  double playbackSpeed = 1.25;

  @override
  Duration position = const Duration(seconds: 20);

  @override
  Duration? duration = const Duration(minutes: 4);

  @override
  Future<void> seek(Duration value) async { seekCalls.add(value); }

  @override
  Future<void> setPlaybackSpeed(double value) async {
    playbackSpeed = value;
    speedCalls.add(value);
  }

  @override
  Future<void> playAuxiliarySound(Uri uri, {required double volume, Duration startPosition = Duration.zero, Duration? endPosition}) async {
    auxiliaryCalls.add('play:${uri.toString()}:${volume.toString()}');
    if (throwOnAuxiliaryPlay) throw StateError('auxiliary playback rejected');
  }

  @override
  Future<void> setAuxiliarySoundVolume(double volume) async { auxiliaryCalls.add('volume:${volume.toString()}'); }

  @override
  Future<void> stopAuxiliarySound() async { auxiliaryCalls.add('stop'); }

  @override
  Future<void> setDeckEqOverlay({
    required String deck,
    required List<double> centersHz,
    required List<double> gainsDb,
  }) async {
    setCalls.add(_DeckOverlayCall(
      deck,
      List<double>.from(centersHz),
      List<double>.from(gainsDb),
    ));
  }

  @override
  Future<void> clearDeckEqOverlay({required String deck}) async {
    clearCalls.add(deck);
    if (throwOnClearDeck == deck) {
      throw StateError('clear failed for $deck');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
