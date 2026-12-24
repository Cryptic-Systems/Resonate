import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'resonate_permission_service.dart';

class AudioEffectsBridge {
  static const MethodChannel _channel =
      MethodChannel('com.aetherion.resonate/audio_effects');

  /// Android Visualizer reads a limited playback spectrum, not microphone
  /// recordings. Request permission only when the user is using visualization.
  static Future<bool> requestVisualizationPermission() async {
    try {
      return await ResonatePermissionService.requestMicrophone();
    } catch (e) {
      debugPrint('Visualization permission request failed: $e');
      return false;
    }
  }

  /// Reads the current optional microphone grant without showing a prompt.
  static Future<bool> hasVisualizationPermission() async {
    try {
      return (await ResonatePermissionService.status()).microphone;
    } catch (e) {
      debugPrint('Reading visualization permission failed: $e');
      return false;
    }
  }

  static Future<void> refreshVisualizers() async {
    try {
      await _channel.invokeMethod('refreshVisualizers');
    } catch (e) {
      debugPrint('Refreshing playback visualizers failed: $e');
    }
  }

  static Future<void> attachToSession(int sessionId) async {
    if (sessionId <= 0) return;
    try {
      await _channel.invokeMethod('attachToSession', {'sessionId': sessionId});
    } catch (e) {
      debugPrint('AudioEffectsBridge.attachToSession failed: $e');
    }
  }

  static Future<void> detachFromSession(int sessionId) async {
    if (sessionId <= 0) return;
    try {
      await _channel.invokeMethod('detachFromSession', {'sessionId': sessionId});
    } catch (e) {
      debugPrint('AudioEffectsBridge.detachFromSession failed: $e');
    }
  }

  static Future<void> setBassBoost(double strength) async {
    try {
      final s = (strength.clamp(0.0, 1.0) * 1000).round();
      await _channel.invokeMethod('setBassBoost', {'strength': s});
    } catch (e) {
      debugPrint('setBassBoost failed: $e');
    }
  }

  static Future<void> setVirtualizer(double strength) async {
    try {
      final s = (strength.clamp(0.0, 1.0) * 1000).round();
      await _channel.invokeMethod('setVirtualizer', {'strength': s});
    } catch (e) {
      debugPrint('setVirtualizer failed: $e');
    }
  }

  static Future<void> setReverb(double strength) async {
    try {
      final amount = strength.clamp(0.0, 1.0).toDouble();
      // Zero is the explicit disabled sentinel. Android EnvironmentalReverb
      // accepts -900..0 millibels; reserve 0 for off and map enabled values
      // to -900..-1 so positive settings never exceed the platform range.
      final s = amount <= 0 ? 0 : (-900 + (amount * 899).round());
      await _channel.invokeMethod('setReverb', {'strength': s});
    } catch (e) {
      debugPrint('setReverb failed: $e');
    }
  }

  /// Configure DSP-ENGINE v0.6 shared headroom and adaptive processors.
  /// Analysis hints are intentionally separate because they belong to a track/deck.
  static Future<Map<String, dynamic>?> setLiveDspIntelligenceConfig({
    double bassWeight = 0.50,
    double preampWeight = 0.20,
    double gainWeight = 0.30,
    bool autoPreampEnabled = false,
    double autoPreampTargetDb = 0,
    bool autoVirtualBassEnabled = false,
    double autoVirtualBassTarget = 0.55,
    bool silenceHygieneEnabled = false,
    double silenceThresholdDb = -70,
    double silenceHoldMs = 500,
  }) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspIntelligenceConfig', {
        'bassWeight': bassWeight,
        'preampWeight': preampWeight,
        'gainWeight': gainWeight,
        'autoPreampEnabled': autoPreampEnabled,
        'autoPreampTargetDb': autoPreampTargetDb,
        'autoVirtualBassEnabled': autoVirtualBassEnabled,
        'autoVirtualBassTarget': autoVirtualBassTarget,
        'silenceHygieneEnabled': silenceHygieneEnabled,
        'silenceThresholdDb': silenceThresholdDb,
        'silenceHoldMs': silenceHoldMs,
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspIntelligenceConfig failed: $e');
    }
    return null;
  }

  /// Configure DSP-ENGINE online auto-bass and auto-DVC.
  static Future<Map<String, dynamic>?> setLiveDspAutoDynamicsConfig({
    bool autoBassEnabled = false,
    double autoBassTargetDb = 4,
    double autoBassMarginDb = 1,
    double autoBassFreqHz = 80,
    bool autoGainEnabled = false,
    double autoGainTargetRmsDb = -18,
    double autoGainBiasDb = 0,
    double autoGainMaxBoostDb = 6,
    double autoGainMaxCutDb = 12,
    double autoGainWindowMs = 400,
  }) async {
    final values = <double>[
      autoBassTargetDb, autoBassMarginDb, autoBassFreqHz,
      autoGainTargetRmsDb, autoGainBiasDb, autoGainMaxBoostDb,
      autoGainMaxCutDb, autoGainWindowMs,
    ];
    if (values.any((value) => !value.isFinite) ||
        autoBassTargetDb < 0 || autoBassTargetDb > 12 ||
        autoBassMarginDb < 0 || autoBassMarginDb > 12 ||
        autoBassFreqHz < 40 || autoBassFreqHz > 160 ||
        autoGainTargetRmsDb < -30 || autoGainTargetRmsDb > -8 ||
        autoGainBiasDb < -6 || autoGainBiasDb > 6 ||
        autoGainMaxBoostDb < 0 || autoGainMaxBoostDb > 12 ||
        autoGainMaxCutDb < 0 || autoGainMaxCutDb > 24 ||
        autoGainWindowMs < 200 || autoGainWindowMs > 3000) {
      return null;
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'setLiveDspAutoDynamicsConfig',
        {
          'autoBassEnabled': autoBassEnabled,
          'autoBassTargetDb': autoBassTargetDb,
          'autoBassMarginDb': autoBassMarginDb,
          'autoBassFreqHz': autoBassFreqHz,
          'autoGainEnabled': autoGainEnabled,
          'autoGainTargetRmsDb': autoGainTargetRmsDb,
          'autoGainBiasDb': autoGainBiasDb,
          'autoGainMaxBoostDb': autoGainMaxBoostDb,
          'autoGainMaxCutDb': autoGainMaxCutDb,
          'autoGainWindowMs': autoGainWindowMs,
        },
      );
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspAutoDynamicsConfig failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> setLiveDspPreampDb(double db) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspPreampDb', {
        'db': db.clamp(-12.0, 12.0),
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspPreampDb failed: $e');
    }
    return null;
  }

  /// Set the native Digital Volume Control gain, independent of EQ preamp.
  /// The native engine smooths the transition; range is -24 dB to +6 dB.
  static Future<Map<String, dynamic>?> setLiveDspDvc({
    bool enabled = true,
    required double db,
    bool smoothing = true,
    double smoothingMs = 15,
  }) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspDvc', {
        'enabled': enabled,
        'db': db.clamp(-120.0, 24.0),
        'smoothing': smoothing,
        'smoothingMs': smoothingMs.clamp(0.0, 200.0),
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspDvc failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> setLiveDspDvcDb(double db) =>
      setLiveDspDvc(db: db);

  static Future<Map<String, dynamic>?> setLiveDspEqBands({
    List<double>? centersHz,
    required List<double> gainsDb,
    bool enabled = true,
  }) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspEqBands', {
        if (centersHz != null) 'centersHz': centersHz,
        'gainsDb': gainsDb,
        'enabled': enabled,
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspEqBands failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> setLiveDspSpeakerMode(bool enabled) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspSpeakerMode', {
        'enabled': enabled,
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspSpeakerMode failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> setLiveDspVirtualBass(double amount) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspVirtualBass', {
        'amount': amount.clamp(0.0, 1.0),
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspVirtualBass failed: $e');
    }
    return null;
  }

  /// Returns 32 inexpensive FFT magnitude bands captured from active playback sessions.
  /// Unsupported devices/routes return silence and never affect playback.
  static Future<List<double>> getAudioSpectrum() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('getAudioSpectrum');
      if (raw is List) {
        return raw.map((value) => (value as num).toDouble().clamp(0.0, 1.0)).toList(growable: false);
      }
    } catch (e) {
      debugPrint('getAudioSpectrum failed: $e');
    }
    return const <double>[];
  }

  /// Apply measured PCM analysis to one physical Media3 deck. Callers must
  /// validate current PlaybackControlArbiter ownership before this live write.
  static Future<bool> setLiveDspDeckAnalysisHint({
    required String deckId,
    required String songId,
    required double samplePeakDb,
    required double truePeakDb,
    required double rmsDb,
    required double crestDb,
    required double bassEnergyDb,
    double? maxSafeBassDb,
  }) async {
    final result = await setLiveDspDeckAnalysisHintDetailed(
      deckId: deckId,
      songId: songId,
      samplePeakDb: samplePeakDb,
      truePeakDb: truePeakDb,
      rmsDb: rmsDb,
      crestDb: crestDb,
      bassEnergyDb: bassEnergyDb,
      maxSafeBassDb: maxSafeBassDb,
    );
    return result['ok'] == true;
  }

  /// Detailed result preserves the native registry's rejection reason.
  static Future<Map<String, dynamic>> setLiveDspDeckAnalysisHintDetailed({
    required String deckId,
    required String songId,
    required double samplePeakDb,
    required double truePeakDb,
    required double rmsDb,
    required double crestDb,
    required double bassEnergyDb,
    double? maxSafeBassDb,
  }) async {
    if (!const {'A', 'B'}.contains(deckId)) {
      return <String, dynamic>{'ok': false, 'reason': 'invalid_deck'};
    }
    if (songId.trim().isEmpty) {
      return <String, dynamic>{'ok': false, 'reason': 'blank_song_id'};
    }
    final metrics = [
      samplePeakDb, truePeakDb, rmsDb, crestDb, bassEnergyDb,
    ];
    if (metrics.any((value) => !value.isFinite) ||
        samplePeakDb < -160 || samplePeakDb > 6 ||
        truePeakDb < -160 || truePeakDb > 6 ||
        rmsDb < -160 || rmsDb > 0.1 ||
        crestDb < 0 || crestDb > 30 ||
        bassEnergyDb < -160 || bassEnergyDb > 0.1 ||
        (maxSafeBassDb != null &&
            (!maxSafeBassDb.isFinite || maxSafeBassDb < 0 || maxSafeBassDb > 18))) {
      return <String, dynamic>{'ok': false, 'reason': 'invalid_metrics'};
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspDeckAnalysisHint', {
        'deckId': deckId,
        'songId': songId,
        'samplePeakDb': samplePeakDb,
        'truePeakDb': truePeakDb,
        'rmsDb': rmsDb,
        'crestDb': crestDb,
        'bassEnergyDb': bassEnergyDb,
        'maxSafeBassDb': maxSafeBassDb ?? 24.0,
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
      return <String, dynamic>{'ok': false, 'reason': 'invalid_native_response'};
    } catch (e) {
      debugPrint('setLiveDspDeckAnalysisHint failed: $e');
      return <String, dynamic>{
        'ok': false,
        'reason': 'platform_exception',
        'error': e.toString(),
      };
    }
  }

  /// Apply a reviewed Psychic 31-band plan to one physical deck.
  /// This is deliberately separate from the manual EQ bank and requires an
  /// exact track + current output-route identity match in the native registry.
  static Future<Map<String, dynamic>> setLiveDspDeckAdaptiveEqPlan({
    required String deckId,
    required String songId,
    required List<double> gainsDb,
    required double confidence,
    required int status,
    required int routeIdentity,
    required int deviceKind,
    double transitionMs = 25,
    bool allowExperimentalStatus = false,
  }) async {
    if (!const {'A', 'B'}.contains(deckId)) {
      return <String, dynamic>{'ok': false, 'reason': 'invalid_deck'};
    }
    if (songId.trim().isEmpty) {
      return <String, dynamic>{'ok': false, 'reason': 'blank_song_id'};
    }
    if (gainsDb.length != 31 ||
        gainsDb.any((gain) => !gain.isFinite || gain < -12 || gain > 12)) {
      return <String, dynamic>{'ok': false, 'reason': 'invalid_gains'};
    }
    if (!confidence.isFinite || confidence < 0 || confidence > 1 ||
        (!allowExperimentalStatus && (status < 0 || (status & 1) != 0)) ||
        routeIdentity <= 0 || deviceKind < 0 || deviceKind > 10 ||
        !transitionMs.isFinite ||
        transitionMs < 0 || transitionMs > 500) {
      return <String, dynamic>{'ok': false, 'reason': 'invalid_or_insufficient_plan'};
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'setLiveDspDeckAdaptiveEqPlan',
        {
          'deckId': deckId,
          'songId': songId,
          'gainsDb': gainsDb,
          'confidence': confidence,
          'status': status,
          'routeIdentity': routeIdentity,
          'deviceKind': deviceKind,
          'transitionMs': transitionMs,
          'allowExperimentalStatus': allowExperimentalStatus,
        },
      );
      if (raw is Map) return Map<String, dynamic>.from(raw);
      return <String, dynamic>{'ok': false, 'reason': 'invalid_native_response'};
    } catch (error) {
      debugPrint('setLiveDspDeckAdaptiveEqPlan failed: $error');
      return <String, dynamic>{'ok': false, 'reason': 'platform_exception', 'error': error.toString()};
    }
  }

  /// Reads the selected output of Media3's active AudioTrack, not every
  /// output Android currently reports as available.
  static Future<Map<String, dynamic>?> getActiveAudioOutputRoute() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('getActiveAudioOutputRoute');
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (error) {
      debugPrint('getActiveAudioOutputRoute failed: $error');
    }
    return null;
  }

  /// Publish the current physical output identity. A route change invalidates
  /// plans calculated for the previous device.
  static Future<void> setLiveDspOutputDeviceContext(
    int routeIdentity,
    int deviceKind,
  ) async {
    if (routeIdentity <= 0 || deviceKind < 0 || deviceKind > 10) return;
    try {
      await _channel.invokeMethod<dynamic>(
        'setLiveDspOutputDeviceContext',
        {'routeIdentity': routeIdentity, 'deviceKind': deviceKind},
      );
    } catch (error) {
      debugPrint('setLiveDspOutputDeviceContext failed: $error');
    }
  }

  static Future<bool> clearLiveDspAdaptiveEqPlans() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('clearLiveDspAdaptiveEqPlans');
      return raw is Map && raw['ok'] == true;
    } catch (error) {
      debugPrint('clearLiveDspAdaptiveEqPlans failed: $error');
      return false;
    }
  }

  static Future<Map<String, dynamic>?> getLiveDspStatus() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('getLiveDspStatus');
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('getLiveDspStatus failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> setLiveDspParametricEqBands({
    required List<double> frequenciesHz,
    required List<double> gainsDb,
    required List<double> qs,
    required List<int> types,
    bool enabled = true,
  }) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspParametricEqBands', {
        'frequenciesHz': frequenciesHz,
        'gainsDb': gainsDb,
        'qs': qs,
        'types': types,
        'enabled': enabled,
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspParametricEqBands failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> setLiveDspLimiterConfig({
    required bool enabled,
    required int mode,
    required double thresholdDb,
    required double releaseMs,
    required double attackMs,
    required double lookaheadMs,
    required double kneeDb,
  }) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspLimiterConfig', {
        'enabled': enabled,
        'mode': mode.clamp(0, 3),
        'thresholdDb': thresholdDb.clamp(-24.0, 0.0),
        'releaseMs': releaseMs.clamp(1.0, 2000.0),
        'attackMs': attackMs.clamp(0.01, 100.0),
        'lookaheadMs': lookaheadMs.clamp(0.0, 40.0),
        'kneeDb': kneeDb.clamp(0.0, 12.0),
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspLimiterConfig failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> setLiveDspDither({
    required bool enabled,
    required int mode,
  }) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspDither', {
        'enabled': enabled,
        'mode': mode.clamp(0, 2),
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspDither failed: $e');
    }
    return null;
  }

  static Future<void> release() async {
    try {
      await _channel.invokeMethod('release');
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> setLiveDspLimiterCeiling({
    required double highDb,
    required double lowDb,
  }) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspLimiterCeiling', {
        'highDb': highDb.clamp(-12.0, -0.05),
        'lowDb': lowDb.clamp(-12.0, -0.05),
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspLimiterCeiling failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> setLiveDspCrossoverHz(double hz) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('setLiveDspCrossoverHz', {
        'hz': hz.clamp(80.0, 200.0),
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('setLiveDspCrossoverHz failed: $e');
    }
    return null;
  }
}
