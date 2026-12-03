import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/backup_change_tracker.dart';

double _clampParametric(double value, double min, double max) =>
    value.isFinite ? value.clamp(min, max).toDouble() : 0.0.clamp(min, max).toDouble();

/// One native parametric EQ section. Type values match DSP-ENGINE's C ABI:
/// 0 peak, 1 low shelf, 2 high shelf, 3 low-pass, 4 high-pass.
class ParametricEqBand {
  final double frequencyHz;
  final double gainDb;
  final double q;
  final int type;

  const ParametricEqBand({
    required this.frequencyHz,
    this.gainDb = 0,
    this.q = 4.3,
    this.type = 0,
  });

  ParametricEqBand copyWith({
    double? frequencyHz,
    double? gainDb,
    double? q,
    int? type,
  }) => ParametricEqBand(
        frequencyHz: _clampParametric(frequencyHz ?? this.frequencyHz, 20, 20000),
        gainDb: _clampParametric(gainDb ?? this.gainDb, -24, 24),
        q: _clampParametric(q ?? this.q, 0.1, 18),
        type: (type ?? this.type).clamp(0, 4).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'frequencyHz': frequencyHz,
        'gainDb': gainDb,
        'q': q,
        'type': type,
      };

  factory ParametricEqBand.fromJson(dynamic value) {
    if (value is! Map) {
      throw const FormatException('Invalid parametric EQ band.');
    }
    double number(String key, double fallback, double min, double max) {
      final raw = value[key];
      if (raw == null) return fallback;
      if (raw is! num || !raw.toDouble().isFinite) {
        throw FormatException('Invalid parametric EQ band field: $key.');
      }
      return raw.toDouble().clamp(min, max).toDouble();
    }
    final rawType = value['type'];
    if (rawType != null && (rawType is! num || !rawType.toDouble().isFinite)) {
      throw const FormatException('Invalid parametric EQ band type.');
    }
    final type = rawType is num ? rawType.toInt().clamp(0, 4).toInt() : 0;
    return ParametricEqBand(
      frequencyHz: number('frequencyHz', 1000, 20, 20000),
      gainDb: number('gainDb', 0, -24, 24),
      q: number('q', 4.3, 0.1, 18),
      type: type,
    );
  }
}

/// Canonical, versioned snapshot for Resonate's native DSP user settings.
///
/// Fields remain independent by design: EQ preamp is not DVC, and neither is
/// the transport/crossfade envelope. Existing preference keys are read as a
/// migration source; new writes use one JSON document.
class DspSettings {
  static const int schemaVersion = 7;
  static const String preferenceKey = 'resonate_dsp_settings_v1';
  static Future<void> _writeQueue = Future<void>.value();

  final bool masterEnabled;
  final bool eqEnabled;
  final String preset;
  final List<double> eqBandGainsDb;
  final List<ParametricEqBand> parametricEqBands;
  final double preampDb;
  final bool autoEqHeadroom;
  final double dvcDb;
  final bool dvcEnabled;
  final bool dvcSmoothing;
  final double dvcSmoothingMs;
  final bool limiterEnabled;
  /// 0 fast, 1 lookahead, 2 true-peak, 3 two-band.
  final int limiterMode;
  final double limiterThresholdDb;
  final double limiterReleaseMs;
  final double limiterAttackMs;
  final double limiterLookaheadMs;
  final double limiterKneeDb;
  final bool ditherEnabled;
  /// 0 none, 1 TPDF, 2 shaped.
  final int ditherMode;
  /// Legacy single-ceiling field retained for old call sites and migrations.
  final double limiterCeilingDb;
  final double limiterHighCeilingDb;
  final double limiterLowCeilingDb;
  final double crossoverHz;
  final bool speakerProtectionEnabled;
  final double virtualBassAmount;
  final double headroomBassWeight;
  final double headroomPreampWeight;
  final double headroomGainWeight;
  final bool autoPreampEnabled;
  final double autoPreampTargetDb;
  final bool autoVirtualBassEnabled;
  final double autoVirtualBassTarget;
  final bool silenceHygieneEnabled;
  final double silenceThresholdDb;
  final double silenceHoldMs;
  final bool autoBassEnabled;
  final double autoBassTargetDb;
  final double autoBassMarginDb;
  final double autoBassFreqHz;
  final bool autoGainEnabled;
  final double autoGainTargetRmsDb;
  final double autoGainBiasDb;
  final double autoGainMaxBoostDb;
  final double autoGainMaxCutDb;
  final double autoGainWindowMs;
  final bool effectsEnabled;
  final double reverbAmount;
  final double virtualizerAmount;

  DspSettings({
    this.masterEnabled = true,
    this.eqEnabled = true,
    this.preset = 'Flat',
    List<double> eqBandGainsDb = const [],
    List<ParametricEqBand> parametricEqBands = const [],
    this.preampDb = 0,
    this.autoEqHeadroom = false,
    this.dvcDb = 0,
    this.dvcEnabled = true,
    this.dvcSmoothing = true,
    this.dvcSmoothingMs = 15,
    this.limiterEnabled = true,
    this.limiterMode = 0,
    this.limiterThresholdDb = -1,
    this.limiterReleaseMs = 50,
    this.limiterAttackMs = 0.1,
    this.limiterLookaheadMs = 2,
    this.limiterKneeDb = 0,
    this.ditherEnabled = false,
    this.ditherMode = 1,
    this.limiterCeilingDb = -1,
    this.limiterHighCeilingDb = -0.5,
    this.limiterLowCeilingDb = -0.2,
    this.crossoverHz = 120,
    this.speakerProtectionEnabled = false,
    this.virtualBassAmount = 0,
    this.headroomBassWeight = 0.50,
    this.headroomPreampWeight = 0.20,
    this.headroomGainWeight = 0.30,
    this.autoPreampEnabled = false,
    this.autoPreampTargetDb = 0,
    this.autoVirtualBassEnabled = false,
    this.autoVirtualBassTarget = 0.55,
    this.silenceHygieneEnabled = false,
    this.silenceThresholdDb = -70,
    this.silenceHoldMs = 500,
    this.autoBassEnabled = false,
    this.autoBassTargetDb = 4,
    this.autoBassMarginDb = 1,
    this.autoBassFreqHz = 80,
    this.autoGainEnabled = false,
    this.autoGainTargetRmsDb = -18,
    this.autoGainBiasDb = 0,
    this.autoGainMaxBoostDb = 6,
    this.autoGainMaxCutDb = 12,
    this.autoGainWindowMs = 400,
    this.effectsEnabled = true,
    this.reverbAmount = 0,
    this.virtualizerAmount = 0,
  })  : eqBandGainsDb = List<double>.unmodifiable(
          eqBandGainsDb.map((v) => _clamp(v, -12, 12)),
        ),
        parametricEqBands = List<ParametricEqBand>.unmodifiable(
          parametricEqBands.take(31).map((band) => band.copyWith()),
        );

  static double _clamp(double value, double min, double max) =>
      value.isFinite ? value.clamp(min, max).toDouble() : 0.0.clamp(min, max).toDouble();

  DspSettings copyWith({
    bool? masterEnabled,
    bool? eqEnabled,
    String? preset,
    List<double>? eqBandGainsDb,
    List<ParametricEqBand>? parametricEqBands,
    double? preampDb,
    bool? autoEqHeadroom,
    double? dvcDb,
    bool? dvcEnabled,
    bool? dvcSmoothing,
    double? dvcSmoothingMs,
    bool? limiterEnabled,
    int? limiterMode,
    double? limiterThresholdDb,
    double? limiterReleaseMs,
    double? limiterAttackMs,
    double? limiterLookaheadMs,
    double? limiterKneeDb,
    bool? ditherEnabled,
    int? ditherMode,
    double? limiterCeilingDb,
    double? limiterHighCeilingDb,
    double? limiterLowCeilingDb,
    double? crossoverHz,
    bool? speakerProtectionEnabled,
    double? virtualBassAmount,
    double? headroomBassWeight,
    double? headroomPreampWeight,
    double? headroomGainWeight,
    bool? autoPreampEnabled,
    double? autoPreampTargetDb,
    bool? autoVirtualBassEnabled,
    double? autoVirtualBassTarget,
    bool? silenceHygieneEnabled,
    double? silenceThresholdDb,
    double? silenceHoldMs,
    bool? autoBassEnabled,
    double? autoBassTargetDb,
    double? autoBassMarginDb,
    double? autoBassFreqHz,
    bool? autoGainEnabled,
    double? autoGainTargetRmsDb,
    double? autoGainBiasDb,
    double? autoGainMaxBoostDb,
    double? autoGainMaxCutDb,
    double? autoGainWindowMs,
    bool? effectsEnabled,
    double? reverbAmount,
    double? virtualizerAmount,
  }) => DspSettings(
        masterEnabled: masterEnabled ?? this.masterEnabled,
        eqEnabled: eqEnabled ?? this.eqEnabled,
        preset: preset ?? this.preset,
        eqBandGainsDb: eqBandGainsDb ?? this.eqBandGainsDb,
        parametricEqBands: parametricEqBands ?? this.parametricEqBands,
        preampDb: _clamp(preampDb ?? this.preampDb, -6, 6),
        autoEqHeadroom: autoEqHeadroom ?? this.autoEqHeadroom,
        dvcDb: _clamp(dvcDb ?? this.dvcDb, -120, 24),
        dvcEnabled: dvcEnabled ?? this.dvcEnabled,
        dvcSmoothing: dvcSmoothing ?? this.dvcSmoothing,
        dvcSmoothingMs: _clamp(dvcSmoothingMs ?? this.dvcSmoothingMs, 0, 200),
        limiterEnabled: limiterEnabled ?? this.limiterEnabled,
        limiterMode: (limiterMode ?? this.limiterMode).clamp(0, 3).toInt(),
        limiterThresholdDb: _clamp(limiterThresholdDb ?? this.limiterThresholdDb, -24, 0),
        limiterReleaseMs: _clamp(limiterReleaseMs ?? this.limiterReleaseMs, 1, 2000),
        limiterAttackMs: _clamp(limiterAttackMs ?? this.limiterAttackMs, 0.01, 100),
        limiterLookaheadMs: _clamp(limiterLookaheadMs ?? this.limiterLookaheadMs, 0, 40),
        limiterKneeDb: _clamp(limiterKneeDb ?? this.limiterKneeDb, 0, 12),
        ditherEnabled: ditherEnabled ?? this.ditherEnabled,
        ditherMode: (ditherMode ?? this.ditherMode).clamp(0, 2).toInt(),
        limiterCeilingDb: _clamp(limiterCeilingDb ?? this.limiterCeilingDb, -12, 0),
        limiterHighCeilingDb: _clamp(
          limiterHighCeilingDb ?? limiterCeilingDb ?? this.limiterHighCeilingDb,
          -12, -0.05),
        limiterLowCeilingDb: _clamp(
          limiterLowCeilingDb ?? limiterCeilingDb ?? this.limiterLowCeilingDb,
          -12, -0.05),
        crossoverHz: _clamp(crossoverHz ?? this.crossoverHz, 80, 200),
        speakerProtectionEnabled: speakerProtectionEnabled ?? this.speakerProtectionEnabled,
        virtualBassAmount: _clamp(virtualBassAmount ?? this.virtualBassAmount, 0, 1),
        headroomBassWeight: _clamp(headroomBassWeight ?? this.headroomBassWeight, 0, 1),
        headroomPreampWeight: _clamp(headroomPreampWeight ?? this.headroomPreampWeight, 0, 1),
        headroomGainWeight: _clamp(headroomGainWeight ?? this.headroomGainWeight, 0, 1),
        autoPreampEnabled: autoPreampEnabled ?? this.autoPreampEnabled,
        autoPreampTargetDb: _clamp(autoPreampTargetDb ?? this.autoPreampTargetDb, -12, 12),
        autoVirtualBassEnabled: autoVirtualBassEnabled ?? this.autoVirtualBassEnabled,
        autoVirtualBassTarget: _clamp(autoVirtualBassTarget ?? this.autoVirtualBassTarget, 0, 1),
        silenceHygieneEnabled: silenceHygieneEnabled ?? this.silenceHygieneEnabled,
        silenceThresholdDb: _clamp(silenceThresholdDb ?? this.silenceThresholdDb, -120, -20),
        silenceHoldMs: _clamp(silenceHoldMs ?? this.silenceHoldMs, 50, 5000),
        autoBassEnabled: autoBassEnabled ?? this.autoBassEnabled,
        autoBassTargetDb: _clamp(autoBassTargetDb ?? this.autoBassTargetDb, 0, 12),
        autoBassMarginDb: _clamp(autoBassMarginDb ?? this.autoBassMarginDb, 0, 12),
        autoBassFreqHz: _clamp(autoBassFreqHz ?? this.autoBassFreqHz, 40, 160),
        autoGainEnabled: autoGainEnabled ?? this.autoGainEnabled,
        autoGainTargetRmsDb: _clamp(autoGainTargetRmsDb ?? this.autoGainTargetRmsDb, -30, -8),
        autoGainBiasDb: _clamp(autoGainBiasDb ?? this.autoGainBiasDb, -6, 6),
        autoGainMaxBoostDb: _clamp(autoGainMaxBoostDb ?? this.autoGainMaxBoostDb, 0, 12),
        autoGainMaxCutDb: _clamp(autoGainMaxCutDb ?? this.autoGainMaxCutDb, 0, 24),
        autoGainWindowMs: _clamp(autoGainWindowMs ?? this.autoGainWindowMs, 200, 3000),
        effectsEnabled: effectsEnabled ?? this.effectsEnabled,
        reverbAmount: _clamp(reverbAmount ?? this.reverbAmount, 0, 1),
        virtualizerAmount: _clamp(virtualizerAmount ?? this.virtualizerAmount, 0, 1),
      );

  Map<String, dynamic> toJson() => {
        'version': schemaVersion,
        'masterEnabled': masterEnabled,
        'eqEnabled': eqEnabled,
        'preset': preset,
        'eqBandGainsDb': eqBandGainsDb,
        'parametricEqBands': parametricEqBands.map((band) => band.toJson()).toList(),
        'preampDb': preampDb,
        'autoEqHeadroom': autoEqHeadroom,
        'dvcDb': dvcDb,
        'dvcEnabled': dvcEnabled,
        'dvcSmoothing': dvcSmoothing,
        'dvcSmoothingMs': dvcSmoothingMs,
        'limiterEnabled': limiterEnabled,
        'limiterMode': limiterMode,
        'limiterThresholdDb': limiterThresholdDb,
        'limiterReleaseMs': limiterReleaseMs,
        'limiterAttackMs': limiterAttackMs,
        'limiterLookaheadMs': limiterLookaheadMs,
        'limiterKneeDb': limiterKneeDb,
        'ditherEnabled': ditherEnabled,
        'ditherMode': ditherMode,
        'limiterCeilingDb': limiterCeilingDb,
        'limiterHighCeilingDb': limiterHighCeilingDb,
        'limiterLowCeilingDb': limiterLowCeilingDb,
        'crossoverHz': crossoverHz,
        'speakerProtectionEnabled': speakerProtectionEnabled,
        'virtualBassAmount': virtualBassAmount,
        'headroomBassWeight': headroomBassWeight,
        'headroomPreampWeight': headroomPreampWeight,
        'headroomGainWeight': headroomGainWeight,
        'autoPreampEnabled': autoPreampEnabled,
        'autoPreampTargetDb': autoPreampTargetDb,
        'autoVirtualBassEnabled': autoVirtualBassEnabled,
        'autoVirtualBassTarget': autoVirtualBassTarget,
        'silenceHygieneEnabled': silenceHygieneEnabled,
        'silenceThresholdDb': silenceThresholdDb,
        'silenceHoldMs': silenceHoldMs,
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
        'effectsEnabled': effectsEnabled,
        'reverbAmount': reverbAmount,
        'virtualizerAmount': virtualizerAmount,
      };

  factory DspSettings.fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    if (version != 1 && version != 2 && version != 3 && version != 4 && version != 5 && version != 6 && version != schemaVersion) {
      throw const FormatException('Unsupported Resonate DSP settings version.');
    }
    double number(String key, double fallback, double min, double max) {
      final value = json[key];
      if (value is! num || !value.toDouble().isFinite) return fallback;
      return value.toDouble().clamp(min, max).toDouble();
    }

    final rawBands = json['eqBandGainsDb'];
    if (rawBands != null && rawBands is! List) {
      throw const FormatException('Invalid graphic EQ band list.');
    }
    if (rawBands is List && rawBands.length > 31) {
      throw const FormatException('Graphic EQ cannot contain more than 31 bands.');
    }
    if (rawBands is List &&
        rawBands.any((value) => value is! num || !value.toDouble().isFinite)) {
      throw const FormatException('Graphic EQ contains an invalid band value.');
    }
    final bands = rawBands is List
        ? rawBands.map((v) => _clamp((v as num).toDouble(), -12, 12)).toList()
        : <double>[];
    final rawParametric = json['parametricEqBands'];
    if (rawParametric != null && rawParametric is! List) {
      throw const FormatException('Invalid parametric EQ band list.');
    }
    if (rawParametric is List && rawParametric.length > 31) {
      throw const FormatException('Parametric EQ cannot contain more than 31 bands.');
    }
    final parametricBands = rawParametric is List
        ? rawParametric.map(ParametricEqBand.fromJson).toList()
        : <ParametricEqBand>[];
    // Migrate old fixed graphic-EQ gains to peak filters without changing tone.
    const frequencies = [
      20.0, 25, 32, 40, 50, 63, 80, 100, 125, 160,
      200, 250, 315, 400, 500, 630, 800, 1000, 1250, 1600,
      2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000, 20000,
    ];
    // Older studio banks and the original built-in advanced profiles used
    // Q=1.0 on every one-third-octave peak section. That is too broad for this
    // spacing and causes adjacent bands to overlap excessively. Migrate only
    // the recognizable untouched bank; preserve individually tuned Q values.
    // The preset-name exception also repairs already-saved v7 copies of those
    // original built-ins without rewriting unrelated custom parametric EQs.
    const legacyBroadAdvancedPresets = {
      'Resonate Subforge',
      'Resonate Midrange Atlas',
      'Resonate Titan Pulse',
      'Resonate Velvet Drive',
    };
    final isStudioFrequencyGrid = rawParametric is List &&
        parametricBands.length == frequencies.length &&
        parametricBands.asMap().entries.every((entry) =>
            (entry.value.frequencyHz - frequencies[entry.key]).abs() < 0.1);
    final isLegacyBroadStudioBank = version < schemaVersion &&
        isStudioFrequencyGrid &&
        parametricBands.every((band) =>
            (band.q - 1.0).abs() < 0.05 && band.type == 0);
    // The original advanced profiles mixed intentional shelf/narrow-Q sections
    // with the overly broad Q=1.0 default on the remaining peak filters. Repair
    // only those defaulted peak sections; retain the explicit shelf/Q choices.
    final hasOriginalAdvancedQSignature = isStudioFrequencyGrid &&
        parametricBands.any((band) => (band.q - 1.0).abs() < 0.05) &&
        parametricBands.any((band) => (band.q - 1.0).abs() >= 0.05) &&
        parametricBands.every((band) =>
            (band.q - 1.0).abs() < 0.05 ||
            band.q <= 0.8 ||
            band.q >= 3.0) &&
        parametricBands.any((band) => band.gainDb.abs() > 0.01);
    final isOriginalAdvancedProfile =
        isStudioFrequencyGrid &&
        (legacyBroadAdvancedPresets.contains(json['preset']) ||
            hasOriginalAdvancedQSignature);
    final shouldMigrateBroadQ =
        isLegacyBroadStudioBank || isOriginalAdvancedProfile;
    final migratedParametric = rawParametric is List
        ? (shouldMigrateBroadQ
            ? parametricBands
                .map((band) => band.type == 0 && (band.q - 1.0).abs() < 0.05
                    ? band.copyWith(q: 4.3)
                    : band)
                .toList()
            : parametricBands)
        : [
            for (var i = 0; i < bands.length && i < frequencies.length; i++)
              ParametricEqBand(
                frequencyHz: frequencies[i].toDouble(),
                gainDb: bands[i],
                q: 4.3,
                type: 0,
              ),
          ];
    return DspSettings(
      masterEnabled: true, // DSP is a permanent part of the Resonate playback path.
      eqEnabled: true, // EQ is always active in the Resonate playback chain.
      preset: json['preset'] is String ? json['preset'] as String : 'Flat',
      eqBandGainsDb: bands,
      parametricEqBands: migratedParametric,
      preampDb: number('preampDb', 0, -6, 6),
      autoEqHeadroom: json['autoEqHeadroom'] is bool ? json['autoEqHeadroom'] as bool : false,
      dvcDb: number('dvcDb', 0, -120, 24),
      dvcEnabled: json['dvcEnabled'] is bool ? json['dvcEnabled'] as bool : true,
      dvcSmoothing: json['dvcSmoothing'] is bool ? json['dvcSmoothing'] as bool : true,
      dvcSmoothingMs: number('dvcSmoothingMs', 15, 0, 200),
      limiterEnabled: json['limiterEnabled'] is bool ? json['limiterEnabled'] as bool : true,
      limiterMode: (json['limiterMode'] is num ? (json['limiterMode'] as num).toInt() : 0).clamp(0, 3).toInt(),
      limiterThresholdDb: number('limiterThresholdDb', -1, -24, 0),
      limiterReleaseMs: number('limiterReleaseMs', 50, 1, 2000),
      limiterAttackMs: number('limiterAttackMs', 0.1, 0.01, 100),
      limiterLookaheadMs: number('limiterLookaheadMs', 2, 0, 40),
      limiterKneeDb: number('limiterKneeDb', 0, 0, 12),
      ditherEnabled: json['ditherEnabled'] is bool ? json['ditherEnabled'] as bool : false,
      ditherMode: (json['ditherMode'] is num ? (json['ditherMode'] as num).toInt() : 1).clamp(0, 2).toInt(),
      limiterCeilingDb: number('limiterCeilingDb', -1, -12, 0),
      limiterHighCeilingDb: number(
        'limiterHighCeilingDb',
        version == 1 ? number('limiterCeilingDb', -0.5, -12, -0.05) : -0.5,
        -12, -0.05,
      ),
      limiterLowCeilingDb: number(
        'limiterLowCeilingDb',
        version == 1 ? number('limiterCeilingDb', -0.2, -12, -0.05) : -0.2,
        -12, -0.05,
      ),
      crossoverHz: number('crossoverHz', 120, 80, 200),
      speakerProtectionEnabled: json['speakerProtectionEnabled'] is bool ? json['speakerProtectionEnabled'] as bool : false,
      virtualBassAmount: number('virtualBassAmount', 0, 0, 1),
      headroomBassWeight: number('headroomBassWeight', 0.50, 0, 1),
      headroomPreampWeight: number('headroomPreampWeight', 0.20, 0, 1),
      headroomGainWeight: number('headroomGainWeight', 0.30, 0, 1),
      autoPreampEnabled: json['autoPreampEnabled'] is bool ? json['autoPreampEnabled'] as bool : false,
      autoPreampTargetDb: number('autoPreampTargetDb', 0, -12, 12),
      autoVirtualBassEnabled: json['autoVirtualBassEnabled'] is bool ? json['autoVirtualBassEnabled'] as bool : false,
      autoVirtualBassTarget: number('autoVirtualBassTarget', 0.55, 0, 1),
      silenceHygieneEnabled: json['silenceHygieneEnabled'] is bool ? json['silenceHygieneEnabled'] as bool : false,
      silenceThresholdDb: number('silenceThresholdDb', -70, -120, -20),
      silenceHoldMs: number('silenceHoldMs', 500, 50, 5000),
      autoBassEnabled: json['autoBassEnabled'] is bool ? json['autoBassEnabled'] as bool : false,
      autoBassTargetDb: number('autoBassTargetDb', 4, 0, 12),
      autoBassMarginDb: number('autoBassMarginDb', 1, 0, 12),
      autoBassFreqHz: number('autoBassFreqHz', 80, 40, 160),
      autoGainEnabled: json['autoGainEnabled'] is bool ? json['autoGainEnabled'] as bool : false,
      autoGainTargetRmsDb: number('autoGainTargetRmsDb', -18, -30, -8),
      autoGainBiasDb: number('autoGainBiasDb', 0, -6, 6),
      autoGainMaxBoostDb: number('autoGainMaxBoostDb', 6, 0, 12),
      autoGainMaxCutDb: number('autoGainMaxCutDb', 12, 0, 24),
      autoGainWindowMs: number('autoGainWindowMs', 400, 200, 3000),
      effectsEnabled: json['effectsEnabled'] is bool ? json['effectsEnabled'] as bool : true,
      reverbAmount: number('reverbAmount', 0, 0, 1),
      virtualizerAmount: number('virtualizerAmount', 0, 0, 1),
    );
  }

  static DspSettings _readFromPreferences(SharedPreferences prefs) {
    final raw = prefs.getString(preferenceKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return DspSettings.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {
        // Invalid/future schema falls through to legacy migration and safe defaults.
      }
    }
    final hasLegacyBands = List<int>.generate(31, (i) => i)
        .any((i) => prefs.containsKey('eq_studio_band_$i'));
    final bandGains = hasLegacyBands
        ? List<double>.generate(31, (i) => prefs.getDouble('eq_studio_band_$i') ?? 0.0)
        : <double>[];
    return DspSettings(
      masterEnabled: true, // migrate legacy installs to always-on Resonate processing.
      eqEnabled: true, // migrate legacy installs to always-on EQ.
      preset: prefs.getString('equalizer_preset') ?? 'Flat',
      eqBandGainsDb: bandGains,
      preampDb: prefs.getDouble('equalizer_preamp') ?? 0,
      autoEqHeadroom: prefs.getBool('equalizer_auto_headroom') ?? false,
      dvcDb: prefs.getDouble('live_dsp_dvc_db_v1') ?? 0,
      effectsEnabled: prefs.getBool('effects_enabled') ?? true,
      reverbAmount: prefs.getDouble('reverb') ?? 0,
      virtualizerAmount: prefs.getDouble('virtualizer') ?? 0,
    );
  }

  static Future<DspSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final settings = _readFromPreferences(prefs);
    if (prefs.getString(preferenceKey) == null) {
      await save(settings);
    } else {
      try {
        final decoded = jsonDecode(prefs.getString(preferenceKey)!);
        if (decoded is! Map || decoded['version'] != schemaVersion) {
          await save(settings);
        }
      } catch (_) {
        await save(settings);
      }
    }
    return settings;
  }

  /// Atomically read-modify-write the latest canonical snapshot.
  ///
  /// The transform runs inside the same serialized queue as the write, so
  /// overlapping controls cannot save a stale full snapshot over a newer one.
  static Future<void> update(DspSettings Function(DspSettings current) transform) {
    _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final current = _readFromPreferences(prefs);
      final next = transform(current);
      await prefs.setString(preferenceKey, jsonEncode(next.toJson()));
      BackupChangeTracker.changed();
    });
    return _writeQueue;
  }

  /// Save a complete snapshot. Prefer [update] for individual control changes.
  static Future<void> save(DspSettings settings) {
    final snapshot = jsonEncode(settings.toJson());
    _writeQueue = _writeQueue.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(preferenceKey, snapshot);
      BackupChangeTracker.changed();
    });
    return _writeQueue;
  }
}
