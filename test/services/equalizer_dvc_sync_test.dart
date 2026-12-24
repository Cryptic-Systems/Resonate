import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/playback/playback_control_arbiter.dart';
import 'package:resonate/services/audio_output_route.dart';
import 'package:resonate/services/audio_effects_bridge.dart';
import 'package:resonate/services/equalizer_dvc_sync.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.aetherion.resonate/audio_effects');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return <String, dynamic>{'active': true};
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('route safety override waits for transition cleanup before DSP writes',
      () async {
    final arbiter = PlaybackControlArbiter();
    final cleanupGate = Completer<void>();
    var cleanupStarted = false;
    await arbiter.acquire(
      owner: 'dj_transition',
      priority: PlaybackControlPriority.automatic,
      onRevoked: (_) async {
        cleanupStarted = true;
        await cleanupGate.future;
      },
    );

    final update = syncSpeakerPolicy(
      needsSpeakerProtection: true,
      virtualBassAmount: 0.6,
      route: AudioOutputRoute.builtInSpeaker,
      arbiter: arbiter,
    );
    for (var attempt = 0; attempt < 100 && !cleanupStarted; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }

    expect(cleanupStarted, isTrue);
    expect(arbiter.activeOwner, isNull);
    expect(calls, isEmpty);

    cleanupGate.complete();
    await update;

    expect(
      calls.map((call) => call.method),
      containsAll(['setLiveDspSpeakerMode', 'setLiveDspVirtualBass']),
    );
    expect(arbiter.activeOwner, isNull);
    await arbiter.close();
  });

  test('background DSP synchronization does not preempt a DJ transition',
      () async {
    final arbiter = PlaybackControlArbiter();
    final transition = await arbiter.acquire(
      owner: 'dj_transition',
      priority: PlaybackControlPriority.automatic,
    );

    await syncStudioBandsToNativeEq(
      centersHz: const [60, 250, 1000, 4000, 12000],
      gainsDb: const [0, 0, 0, 0, 0],
      enabled: true,
      arbiter: arbiter,
      priority: PlaybackControlPriority.background,
    );

    expect(calls, isEmpty);
    expect(arbiter.activeOwner, 'dj_transition');
    expect(transition!.isCurrent, isTrue);

    await transition.release();
    await arbiter.close();
  });

  test('adaptive DSP controls are serialized independently of manual limiter state',
      () async {
    final intelligence = await AudioEffectsBridge.setLiveDspIntelligenceConfig(
      bassWeight: 0.45,
      preampWeight: 0.25,
      gainWeight: 0.30,
      autoPreampEnabled: true,
      autoPreampTargetDb: -1.5,
      autoVirtualBassEnabled: false,
      autoVirtualBassTarget: 0.6,
      silenceHygieneEnabled: true,
      silenceThresholdDb: -76,
      silenceHoldMs: 700,
    );
    final dynamics = await AudioEffectsBridge.setLiveDspAutoDynamicsConfig(
      autoBassEnabled: true,
      autoBassTargetDb: 3.5,
      autoBassMarginDb: 1.25,
      autoBassFreqHz: 90,
      autoGainEnabled: true,
      autoGainTargetRmsDb: -17,
      autoGainBiasDb: 0.5,
      autoGainMaxBoostDb: 4,
      autoGainMaxCutDb: 9,
      autoGainWindowMs: 650,
    );

    expect(intelligence?['active'], isTrue);
    expect(dynamics?['active'], isTrue);
    expect(calls.map((call) => call.method), [
      'setLiveDspIntelligenceConfig',
      'setLiveDspAutoDynamicsConfig',
    ]);
    final intelligenceArgs = calls[0].arguments as Map;
    expect(intelligenceArgs['autoPreampEnabled'], isTrue);
    expect(intelligenceArgs['autoVirtualBassEnabled'], isFalse);
    expect(intelligenceArgs['silenceThresholdDb'], -76);
    expect(intelligenceArgs['silenceHoldMs'], 700);
    final dynamicsArgs = calls[1].arguments as Map;
    expect(dynamicsArgs['autoBassEnabled'], isTrue);
    expect(dynamicsArgs['autoGainEnabled'], isTrue);
    expect(dynamicsArgs['autoGainMaxBoostDb'], 4);
    expect(dynamicsArgs['autoGainMaxCutDb'], 9);
    // Limiter enablement is deliberately absent from these adaptive payloads.
    expect(intelligenceArgs.containsKey('limiterEnabled'), isFalse);
    expect(dynamicsArgs.containsKey('limiterEnabled'), isFalse);
  });

}
