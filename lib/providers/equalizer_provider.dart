import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/dsp_settings.dart';
import '../playback/playback_control_arbiter.dart';
import '../models/resonate_sound_profile.dart';
import '../services/eq_lean_store.dart';
import '../services/resonate_dsp_pipeline.dart';
import 'music_provider.dart';
import 'bluetooth_provider.dart';
import '../services/audio_effects_bridge.dart';
import '../services/audio_output_route.dart';
import '../services/equalizer_dvc_sync.dart';
import '../services/backup_change_tracker.dart';

/// One band in the app's fixed 10-band software curve (source of truth).
class StudioBand {
  final int index;
  double frequencyHz;
  String label;
  double gainDb;

  StudioBand({
    required this.index,
    required this.frequencyHz,
    required this.label,
    this.gainDb = 0.0,
  });
}

/// Hardware band exposed by legacy hardware equalizer (device-dependent count).
class EqualizerBandState {
  final int index;
  final double centerFrequency;
  final double minGain;
  final double maxGain;
  double gain;

  EqualizerBandState({
    required this.index,
    required this.centerFrequency,
    required this.minGain,
    required this.maxGain,
    required this.gain,
  });
}

class EqualizerPreset {
  final String name;
  final String category;
  final List<double> gains; // 10 values, dB
  final bool isCustom;

  const EqualizerPreset({
    required this.name,
    required this.category,
    required this.gains,
    this.isCustom = false,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'category': category,
        'gains': gains,
        'isCustom': isCustom,
      };

  factory EqualizerPreset.fromJson(Map<String, dynamic> json) => EqualizerPreset(
        name: json['name'] as String? ?? 'Custom',
        category: json['category'] as String? ?? 'Custom',
        gains: ((json['gains'] as List?) ?? const []).map((e) => (e as num).toDouble()).toList(),
        isCustom: json['isCustom'] as bool? ?? true,
      );
}

/// Software 10-band equalizer model.
///
/// Android's [legacy hardware equalizer] only exposes as many bands as the device DSP
/// provides (often 5). This provider always owns a fixed 10-band studio curve
/// and maps it onto hardware bands. Preamp is applied via
/// [legacy hardware loudness enhancer] when available.
class EqualizerProvider extends ChangeNotifier {
  dynamic _androidEqualizer;
  dynamic _loudnessEnhancer;

  final List<StudioBand> studioBands = [];
  List<ParametricEqBand> parametricEqBands = <ParametricEqBand>[];
  final List<EqualizerBandState> bandStates = []; // hardware mirror
  final Map<String, double> bands = {}; // label → gain for legacy callers

  bool isEnabled = true; // Permanent: Resonate always processes the playback signal.
  String preset = 'Flat';
  double preamp = 0.0;
  bool autoEqHeadroom = false;
  String? activeSongId;
  List<EqualizerPreset> customPresets = [];
  List<ResonateSoundProfile> customSoundProfiles = [];

  /// 31-band studio control model. The live curve is processed by the
  /// native DSP-ENGINE AudioProcessor in each Media3 deck; Android hardware EQ
  /// remains a read-only capability mirror and is not stacked into playback.
  static const List<double> studioFrequencies = [
    20, 25, 32, 40, 50, 63, 80, 100, 125, 160,
    200, 250, 315, 400, 500, 630, 800, 1000, 1250, 1600,
    2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000, 20000,
  ];

  static const double studioMinDb = -12.0;
  static const double studioMaxDb = 12.0;

  /// Legacy 10-band centers used by older preset definitions.
  static const List<double> _legacy10Hz = [
    31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000,
  ];

  /// Interpolate a short gain list onto the current studio frequency grid.
  static List<double> expandGainsToStudio(List<double> gains) {
    if (gains.length >= studioFrequencies.length) {
      return gains.take(studioFrequencies.length).map((g) => g.clamp(studioMinDb, studioMaxDb).toDouble()).toList();
    }
    if (gains.isEmpty) {
      return List<double>.filled(studioFrequencies.length, 0.0);
    }
    if (gains.length == 1) {
      return List<double>.filled(
        studioFrequencies.length,
        gains.first.clamp(studioMinDb, studioMaxDb).toDouble(),
      );
    }
    // EQ frequency axes are logarithmic. Interpolating in linear Hz bends
    // legacy curves toward the upper edge of each octave and under-shapes
    // the lower-mid / presence region between the old ten-band centers.
    final srcHz = gains.length == 10 ? _legacy10Hz : [
      for (var i = 0; i < gains.length; i++)
        math.exp(
          math.log(studioFrequencies.first) +
              (math.log(studioFrequencies.last) -
                      math.log(studioFrequencies.first)) *
                  (i / (gains.length - 1)),
        ),
    ];
    double at(double hz) {
      if (hz <= srcHz.first) return gains.first;
      if (hz >= srcHz.last) return gains.last;
      final logHz = math.log(hz);
      for (var i = 0; i < srcHz.length - 1; i++) {
        if (hz >= srcHz[i] && hz <= srcHz[i + 1]) {
          final t = (logHz - math.log(srcHz[i])) /
              (math.log(srcHz[i + 1]) - math.log(srcHz[i]));
          return gains[i] + (gains[i + 1] - gains[i]) * t;
        }
      }
      return 0.0;
    }
    return [for (final hz in studioFrequencies) at(hz).clamp(studioMinDb, studioMaxDb).toDouble()];
  }

  MusicProvider? _music;
  BluetoothProvider? _bluetooth;
  bool _learnedEqEnabled = false;
  bool _btProfilesEnabled = false;
  /// The native Resonate DSP path is always enabled; no user bypass exists.
  bool _nativeDspEnabled = true;
  String? _lastLeanSongId;
  BluetoothAudioContext? _lastBtContext;
  final Map<String, String> _btProfilePresets = {};
  final ResonateDspPipeline _dspPipeline = ResonateDspPipeline();

  EqualizerProvider({
    dynamic equalizer,
    dynamic loudnessEnhancer,
    MusicProvider? music,
    BluetoothProvider? bluetooth,
  })  : _androidEqualizer = equalizer,
        _loudnessEnhancer = loudnessEnhancer,
        _music = music,
        _bluetooth = bluetooth {
    _initStudioBands();
    ready = _initialize();
    _music?.addListener(_onMusicChanged);
    _bluetooth?.addListener(_onBluetoothChanged);
    // Output route → speaker protection / virtual bass on live DSP engines.
    unawaited(AudioOutputRouteService.instance.start());
    AudioOutputRouteService.instance.addListener(_onOutputRouteChanged);
    _onOutputRouteChanged();
    // Reconnected: session events drive native DSP only when the user has
    // enabled it. Hardware EQ still binds after playback has been running.
    _music?.onAndroidSession = (sessionId) {
      unawaited(attachNativeSession(sessionId));
      unawaited(AudioOutputRouteService.instance.refreshNow());
    };
    final currentSessionId = _music?.activeAudioSessionId;
    if (currentSessionId != null && currentSessionId > 0) {
      unawaited(attachNativeSession(currentSessionId));
    }
  }

  bool get learnedEqEnabled => _learnedEqEnabled;

  Future<void> setLearnedEqEnabled(bool value) async {
    _learnedEqEnabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('equalizer_learned_eq', value);
      BackupChangeTracker.changed();
    } catch (_) {}
    if (value) unawaited(_applyLeanForCurrent());
    notifyListeners();
  }

  Future<void> rememberLeanForCurrent({bool forArtist = false}) async {
    final song = _music?.currentSong;
    if (song == null) return;
    if (forArtist) {
      await EqLeanStore.rememberArtist(song.artist, preset);
    } else {
      await EqLeanStore.rememberSong(song.id, preset);
    }
    notifyListeners();
  }

  void _onMusicChanged() {
    final playing = _music?.isPlaying ?? false;
    if (playing && !_hardwareBound) {
      unawaited(Future<void>.delayed(const Duration(milliseconds: 1800), () {
        if (_music?.isPlaying == true) unawaited(_bindHardwareAfterPlayback());
      }));
    }
    final id = _music?.currentSong?.id;
    if (id == null || id == _lastLeanSongId) return;
    _lastLeanSongId = id;
    unawaited(_applyLeanForCurrent());
  }

  Future<void> _applyLeanForCurrent() async {
    final requestRevision = ++_leanRequestRevision;
    final manualRevision = _manualPresetRevision;
    final song = _music?.currentSong;
    String? lean;
    if (_learnedEqEnabled && song != null) {
      lean = await EqLeanStore.presetFor(songId: song.id, artist: song.artist);
    }
    // A slow lookup for a previous track must never overwrite a newer track
    // or a profile the listener selected while the lookup was in flight.
    if (requestRevision != _leanRequestRevision ||
        manualRevision != _manualPresetRevision) {
      return;
    }
    lean ??= _btProfilePresetName();
    if (lean == null || lean == preset) return;
    await applyPreset(lean, persistSelection: false);
  }

  String? _btProfilePresetName() {
    if (!_btProfilesEnabled || _bluetooth == null) return null;
    if (!_bluetooth!.bluetoothConnected) return null;
    final key = _bluetooth!.audioContext.name;
    return _btProfilePresets[key];
  }

  void _onBluetoothChanged() {
    final ctx = _bluetooth?.audioContext;
    if (ctx == _lastBtContext) return;
    _lastBtContext = ctx;
    unawaited(_applyLeanForCurrent());
  }

  void _onOutputRouteChanged() {
    final route = AudioOutputRouteService.instance;
    // Adaptive plans are bound to the physical route and device category.
    // Invalidate them on route or manual-classification changes before applying
    // the new route context; a fresh plan must be explicitly reviewed.
    unawaited(AudioEffectsBridge.setLiveDspOutputDeviceContext(
      route.psychicRouteIdentity,
      route.psychicEffectiveDeviceKind,
    ));
    unawaited(AudioEffectsBridge.clearLiveDspAdaptiveEqPlans());
    // Auto DSP posture: phone speaker → protection + virtual bass;
    // headphones / BT → full DSP, light bass; car → full DSP, no virtual bass.
    unawaited(syncSpeakerPolicy(
      needsSpeakerProtection: route.needsSpeakerProtection,
      virtualBassAmount: route.suggestedVirtualBass,
      route: route.route,
      arbiter: _music?.playbackControlArbiter,
      priority: PlaybackControlPriority.safetyOverride,
    ));
  }


  bool get btProfilesEnabled => _btProfilesEnabled;
  bool get nativeDspUserEnabled => _nativeDspEnabled;

  Future<void> setNativeDspEnabled(bool value) async {
    // Compatibility shim for older callers: processing cannot be disabled.
    _nativeDspEnabled = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('equalizer_native_dsp', true);
      await DspSettings.update((settings) => settings.copyWith(masterEnabled: true));
    } catch (_) {}
    // Persisted master state must be applied to the registry even when no sink
    // exists yet; the registry carries it forward to future A/B engines.
    await _withDspProfileLease(
      operation: 'enable_dsp_profile',
      priority: PlaybackControlPriority.interactive,
      action: (lease) async {
        if (_authorizeDspWrite(lease, 'enable_dsp_profile')) {
          await ResonateNativeDspBridge.setEnabled(true);
        }
      },
    );
    final sid = _music?.activeAudioSessionId;
    if (sid != null && sid > 0) unawaited(attachNativeSession(sid));
    notifyListeners();
  }


  Future<void> setBtProfilesEnabled(bool value) async {
    _btProfilesEnabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('equalizer_bt_profiles', value);
      BackupChangeTracker.changed();
    } catch (_) {}
    if (value) unawaited(_applyLeanForCurrent());
    notifyListeners();
  }

  String? btPresetFor(BluetoothAudioContext ctx) => _btProfilePresets[ctx.name];

  Future<void> setBtPreset(BluetoothAudioContext ctx, String presetName) async {
    _btProfilePresets[ctx.name] = presetName;
    await _saveBtProfiles();
    if (_btProfilesEnabled && _bluetooth?.audioContext == ctx) {
      await applyPreset(presetName, persistSelection: false);
    }
    notifyListeners();
  }

  Future<void> _saveBtProfiles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('equalizer_bt_profiles_map', jsonEncode(_btProfilePresets));
      BackupChangeTracker.changed();
    } catch (_) {}
  }

  Future<void> _loadBtProfiles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // The preset-driven Bluetooth switch has been removed from the product
      // UI. Keep old profile data for compatibility, but do not silently change
      // the listener's sound when a route changes.
      _btProfilesEnabled = false;
      await prefs.setBool('equalizer_bt_profiles', false);
      final raw = prefs.getString('equalizer_bt_profiles_map');
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _btProfilePresets
            ..clear()
            ..addAll(decoded.map((k, v) => MapEntry(k.toString(), v.toString())));
        }
      }
    } catch (_) {}
  }

  bool get isAvailable => true; // software curve always available
  bool get hasHardwareEq => _androidEqualizer != null && bandStates.isNotEmpty;
  int get hardwareBandCount => bandStates.length;
  int get studioBandCount => studioBands.length;

  /// Points for drawing a smooth response curve (normalized x 0–1, gain dB).
  List<Offset> responseCurvePoints({int samples = 64}) {
    final pts = <Offset>[];
    if (studioBands.isEmpty) return pts;
    for (var i = 0; i < samples; i++) {
      final t = i / (samples - 1);
      // Log-ish x across studio range
      final minF = studioFrequencies.first;
      final maxF = studioFrequencies.last;
      final hz = minF * math.pow(maxF / minF, t);
      final db = _interpolatedGainAt(hz.toDouble());
      pts.add(Offset(t, db));
    }
    return pts;
  }

  double _interpolatedGainAt(double hz) {
    if (studioBands.isEmpty) return 0;
    if (hz <= studioBands.first.frequencyHz) return studioBands.first.gainDb;
    if (hz >= studioBands.last.frequencyHz) return studioBands.last.gainDb;
    for (var i = 0; i < studioBands.length - 1; i++) {
      final a = studioBands[i];
      final b = studioBands[i + 1];
      if (hz >= a.frequencyHz && hz <= b.frequencyHz) {
        final t = (math.log(hz) - math.log(a.frequencyHz)) /
            (math.log(b.frequencyHz) - math.log(a.frequencyHz));
        return a.gainDb + (b.gainDb - a.gainDb) * t;
      }
    }
    return 0;
  }

  void _initStudioBands() {
    studioBands
      ..clear()
      ..addAll(List.generate(studioFrequencies.length, (i) {
        final hz = studioFrequencies[i];
        return StudioBand(
          index: i,
          frequencyHz: hz,
          label: _labelForFrequency(hz),
          gainDb: 0,
        );
      }));
  }

  static final List<EqualizerPreset> builtInPresets = [
    const EqualizerPreset(name: 'Flat', category: 'Utility', gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    const EqualizerPreset(name: 'Soft', category: 'Utility', gains: [2, 1, 0, 0, -1, -1, 0, 1, 2, 2]),
    const EqualizerPreset(name: 'Warm', category: 'Utility', gains: [3, 2, 1, 1, 0, -1, -1, -1, 0, 1]),
    const EqualizerPreset(name: 'Bright', category: 'Utility', gains: [-1, -1, 0, 0, 1, 2, 3, 4, 4, 4]),
    const EqualizerPreset(name: 'Balanced', category: 'Utility', gains: [2, 1, 0, 1, 2, 1, 0, 1, 2, 2]),
    const EqualizerPreset(name: 'Bass Boost', category: 'Bass', gains: [8, 7, 5, 3, 1, 0, 0, 0, 0, 0]),
    const EqualizerPreset(name: 'Deep Bass', category: 'Bass', gains: [9, 8, 6, 3, 0, -1, -1, 0, 0, 0]),
    const EqualizerPreset(name: 'Sub Focus', category: 'Bass', gains: [10, 9, 5, 1, -1, -2, -1, 0, 0, 0]),
    const EqualizerPreset(name: 'Bass Extreme', category: 'Bass', gains: [11, 10, 7, 2, 0, -2, -1, 0, 1, 1]),
    const EqualizerPreset(name: 'Hip-Hop Bass', category: 'Bass', gains: [9, 7, 4, 1, 0, 1, 2, 1, 1, 2]),
    const EqualizerPreset(name: 'Treble Boost', category: 'Treble', gains: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
    const EqualizerPreset(name: 'Air', category: 'Treble', gains: [0, 0, 0, 0, 0, 0, 1, 2, 4, 5]),
    const EqualizerPreset(name: 'Vocal', category: 'Voice', gains: [-2, -1, 0, 2, 4, 3, 2, 1, 0, -1]),
    const EqualizerPreset(name: 'Vocal Focus', category: 'Voice', gains: [-3, -2, 0, 3, 5, 4, 2, 1, -1, -2]),
    const EqualizerPreset(name: 'Podcast', category: 'Voice', gains: [-3, -2, 1, 4, 5, 3, 0, -2, -3, -4]),
    const EqualizerPreset(name: 'Spoken Word', category: 'Voice', gains: [-2, -1, 1, 3, 4, 3, 1, -1, -2, -3]),
    const EqualizerPreset(name: 'Rock', category: 'Genre', gains: [4, 3, 1, 0, -1, 1, 3, 4, 4, 3]),
    const EqualizerPreset(name: 'Pop', category: 'Genre', gains: [-1, 1, 3, 4, 3, 1, 0, 1, 2, 2]),
    const EqualizerPreset(name: 'Jazz', category: 'Genre', gains: [3, 2, 0, 1, -1, -1, 0, 1, 2, 3]),
    const EqualizerPreset(name: 'Classical', category: 'Genre', gains: [3, 2, 1, 0, -1, -1, 0, 2, 3, 4]),
    const EqualizerPreset(name: 'Electronic', category: 'Genre', gains: [4, 3, 1, 0, -2, 1, 3, 2, 3, 4]),
    const EqualizerPreset(name: 'Acoustic', category: 'Genre', gains: [2, 1, 0, 1, 2, 2, 1, 2, 3, 2]),
    const EqualizerPreset(name: 'Hip-Hop', category: 'Genre', gains: [8, 6, 3, 0, -1, 0, 1, 2, 2, 2]),
    const EqualizerPreset(name: 'R&B', category: 'Genre', gains: [4, 3, 1, 1, 2, 2, 1, 2, 3, 3]),
    const EqualizerPreset(name: 'Metal', category: 'Genre', gains: [4, 3, 0, -2, -1, 2, 4, 3, 2, 2]),
    const EqualizerPreset(name: 'Dance', category: 'Genre', gains: [5, 4, 2, 0, -1, 1, 2, 3, 4, 4]),
    const EqualizerPreset(name: 'Latin', category: 'Genre', gains: [3, 2, 0, 1, 2, 2, 1, 2, 3, 3]),
    const EqualizerPreset(name: 'Reggae', category: 'Genre', gains: [4, 3, 0, -1, 0, 2, 3, 2, 1, 1]),
    const EqualizerPreset(name: 'Live', category: 'Space', gains: [-2, 0, 2, 3, 2, 1, 1, 2, 3, 2]),
    const EqualizerPreset(name: 'Club', category: 'Space', gains: [5, 4, 2, 0, -2, 0, 1, 2, 3, 3]),
    const EqualizerPreset(name: 'Headphones', category: 'Space', gains: [3, 2, 0, 1, 2, 1, 0, 2, 3, 4]),
    const EqualizerPreset(name: 'Car', category: 'Space', gains: [4, 3, 1, 0, 0, 1, 2, 3, 3, 2]),
  ];

  /// First-party Resonate profiles. These are deliberately restrained starting
  /// curves, not claims of universally correct or listening-validated tuning.
  /// Keep these alongside the classic presets so existing names and user
  /// libraries remain compatible.
  static const List<EqualizerPreset> resonatePresets = [
    EqualizerPreset(
      name: 'Resonate Signature',
      category: 'Resonate',
      gains: [1.5, 1.5, 1, 0.5, 0, 0, 0.5, 1, 1.5, 1],
    ),
    EqualizerPreset(
      name: 'Resonate Warmth',
      category: 'Resonate',
      gains: [2, 1.5, 1, 0.5, 0, -0.5, -0.5, 0, 0.5, 0.5],
    ),
    EqualizerPreset(
      name: 'Resonate Clarity',
      category: 'Resonate',
      gains: [-1, -0.5, 0, 0.5, 1, 1.5, 2, 2, 1.5, 1],
    ),
    EqualizerPreset(
      name: 'Resonate Afterhours',
      category: 'Resonate',
      gains: [1.5, 1, 0.5, 0, -0.5, -0.5, 0, 0.5, 0.5, 0],
    ),
    EqualizerPreset(
      name: 'Resonate Pulse',
      category: 'Resonate',
      gains: [2.5, 2, 1, 0, -0.5, 0, 0.5, 1, 1.5, 1],
    ),
    // Listening-context profiles are first-party Resonate curves too. Keep
    // gains intentionally bounded; real-world validation is tracked separately.
    EqualizerPreset(
      name: 'Resonate Deep Bass',
      category: 'Resonate',
      gains: [2.5, 2.25, 1.75, 1, 0.25, -0.5, -0.5, 0, 0, 0],
    ),
    EqualizerPreset(
      name: 'Resonate Drive',
      category: 'Resonate',
      gains: [2.5, 2, 1, 0, 0.5, 1, 1.5, 1, 0.5, 0],
    ),
    EqualizerPreset(
      name: 'Resonate Focus',
      category: 'Resonate',
      gains: [-1, -0.5, 0, 1, 1.5, 1.5, 1, 0, -0.5, -1],
    ),
    EqualizerPreset(
      name: 'Resonate Speaker',
      category: 'Resonate',
      gains: [1.5, 1, 0.5, 0, 0, 0.5, 1, 0.5, 0, -0.5],
    ),
    EqualizerPreset(
      name: 'Resonate Vocal Presence',
      category: 'Resonate',
      gains: [-1, -0.5, 0, 1, 2, 2, 1.5, 1, 0.5, 0],
    ),
  ];

  List<EqualizerPreset> get allPresets => [
        ...builtInPresets,
        ...resonatePresets,
        ...customPresets,
      ];

  static ResonateSoundProfile _advancedProfile({
    required String name,
    required String description,
    required Map<double, double> gains,
    Map<double, double> qValues = const {},
    Map<double, int> filterTypes = const {},
    double preampDb = -3.0,
    int limiterMode = 2,
    double limiterThresholdDb = -1.2,
    double limiterReleaseMs = 75,
    double limiterAttackMs = 0.5,
    double limiterLookaheadMs = 4,
    double limiterKneeDb = 2,
    double crossoverHz = 120,
  }) {
    final filters = [
      for (final hz in studioFrequencies)
        ParametricEqBand(
          frequencyHz: hz,
          gainDb: gains[hz] ?? 0,
          // The studio grid is spaced at roughly one-third octave. A Q of 1.0
          // makes adjacent peak filters overlap much more than intended and
          // can create substantial cumulative boost. Keep the neutral studio
          // default narrow; intentional shelves and custom Q values are explicit.
          q: qValues[hz] ?? 4.3,
          type: filterTypes[hz] ?? 0,
        ),
    ];
    return ResonateSoundProfile(
      id: 'resonate:${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-') }',
      name: name,
      description: description,
      category: 'Resonate Advanced',
      isBuiltIn: true,
      settings: DspSettings(
        preset: name,
        eqBandGainsDb: filters.map((band) => band.gainDb).toList(),
        parametricEqBands: filters,
        preampDb: preampDb,
        autoEqHeadroom: true,
        dvcEnabled: true,
        dvcDb: 0,
        dvcSmoothing: true,
        dvcSmoothingMs: 18,
        limiterEnabled: true,
        limiterMode: limiterMode,
        limiterThresholdDb: limiterThresholdDb,
        limiterReleaseMs: limiterReleaseMs,
        limiterAttackMs: limiterAttackMs,
        limiterLookaheadMs: limiterLookaheadMs,
        limiterKneeDb: limiterKneeDb,
        limiterHighCeilingDb: -0.6,
        limiterLowCeilingDb: -0.4,
        crossoverHz: crossoverHz,
      ),
    );
  }

  /// More assertive, deliberately engineered profiles. Each uses the complete
  /// 31-section parametric bank plus headroom and true-peak protection.
  /// These are creative starting points, not headphone-specific corrections.
  static List<ResonateSoundProfile> get advancedSoundProfileCatalog => [
        _advancedProfile(
          name: 'Resonate Subforge',
          description: 'Deep sub-bass, physical kick weight and a clear upper-mid edge.',
          gains: {
            20: 2.0, 25: 3.0, 32: 4.2, 40: 4.8, 50: 5.0, 63: 4.6,
            80: 3.8, 100: 3.0, 125: 2.2, 160: 1.2, 200: 0.3,
            250: -0.8, 315: -1.2, 400: -0.8, 500: -0.2,
            800: 0.5, 1000: 0.8, 1250: 1.0, 1600: 1.4,
            2000: 1.8, 2500: 1.8, 3150: 1.4, 4000: 0.8,
          },
          qValues: {40: 0.707, 63: 4.0, 100: 3.8, 250: 3.8, 315: 3.8, 2000: 3.6},
          filterTypes: {40: 1},
          preampDb: -5.5,
          limiterMode: 2,
          limiterThresholdDb: -1.4,
          limiterReleaseMs: 90,
          limiterAttackMs: 0.4,
          limiterLookaheadMs: 5,
        ),
        _advancedProfile(
          name: 'Resonate Midrange Atlas',
          description: 'Fills low-mid body, vocal fundamentals and upper-mid presence without a treble spike.',
          gains: {
            63: 0.4, 80: 0.8, 100: 1.0, 125: 1.2, 160: 1.0, 200: 0.8,
            250: 0.6, 315: 1.2, 400: 1.6, 500: 2.0, 630: 2.2,
            800: 2.4, 1000: 2.6, 1250: 2.8, 1600: 2.8, 2000: 2.6,
            2500: 2.2, 3150: 1.8, 4000: 1.2, 5000: 0.6,
          },
          qValues: {
            315: 3.4, 400: 3.5, 500: 3.6, 630: 3.7, 800: 3.8,
            1000: 3.8, 1250: 3.8, 1600: 3.7, 2000: 3.6, 2500: 3.4,
          },
          preampDb: -3.8,
          limiterMode: 2,
          limiterThresholdDb: -1.3,
          limiterReleaseMs: 65,
          limiterAttackMs: 0.35,
          limiterLookaheadMs: 4,
        ),
        _advancedProfile(
          name: 'Resonate Titan Pulse',
          description: 'High-impact bass and forward mids for dense, energetic mixes.',
          gains: {
            20: 1.5, 25: 2.4, 32: 3.5, 40: 4.2, 50: 4.4, 63: 4.1,
            80: 3.6, 100: 3.2, 125: 2.7, 160: 2.0, 200: 1.2,
            250: 0.2, 315: -0.8, 400: -0.5, 500: 0.4,
            630: 0.9, 800: 1.4, 1000: 1.8, 1250: 2.2,
            1600: 2.5, 2000: 2.8, 2500: 2.6, 3150: 2.1,
            4000: 1.4, 5000: 0.8,
          },
          qValues: {40: 0.707, 63: 4.0, 100: 3.8, 315: 3.8, 2000: 3.6},
          filterTypes: {40: 1},
          preampDb: -5.8,
          limiterMode: 2,
          limiterThresholdDb: -1.5,
          limiterReleaseMs: 85,
          limiterAttackMs: 0.3,
          limiterLookaheadMs: 5,
        ),
        _advancedProfile(
          name: 'Resonate Velvet Drive',
          description: 'Dense, warm low mids with a smooth vocal and instrument body.',
          gains: {
            32: 0.8, 40: 1.2, 50: 1.6, 63: 2.0, 80: 2.3, 100: 2.5,
            125: 2.4, 160: 2.2, 200: 1.8, 250: 1.5, 315: 1.3,
            400: 1.2, 500: 1.2, 630: 1.1, 800: 1.0, 1000: 0.9,
            1250: 0.8, 1600: 0.6, 2000: 0.4, 2500: 0.2,
          },
          qValues: {63: 0.707, 80: 3.8, 125: 3.8, 250: 3.8, 400: 3.8, 630: 3.8, 1000: 3.8},
          filterTypes: {63: 1},
          preampDb: -3.2,
          limiterMode: 3,
          limiterThresholdDb: -1.4,
          limiterReleaseMs: 100,
          limiterAttackMs: 0.7,
          limiterLookaheadMs: 2,
          limiterKneeDb: 3,
          crossoverHz: 150,
        ),
      ];

  List<ResonateSoundProfile> get advancedSoundProfiles =>
      advancedSoundProfileCatalog;

  /// Complete DSP snapshots built from Resonate's original tone curves.
  /// Other processing stages retain the conservative canonical defaults.
  List<ResonateSoundProfile> get builtInSoundProfiles {
    final core = resonatePresets.map((item) {
      final gains = expandGainsToStudio(item.gains);
      final filters = [
        for (var i = 0; i < studioFrequencies.length; i++)
          ParametricEqBand(
            frequencyHz: studioFrequencies[i],
            gainDb: gains[i],
            q: 4.3,
            type: 0,
          ),
      ];
      final slug = item.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
      return ResonateSoundProfile(
        id: 'resonate:$slug',
        name: item.name,
        description: 'Resonate tone curve with the standard DSP safety configuration.',
        category: item.category,
        isBuiltIn: true,
        settings: DspSettings().copyWith(
          preset: item.name,
          eqBandGainsDb: gains,
          parametricEqBands: filters,
        ),
      );
    }).toList(growable: false);
    return [...core, ...advancedSoundProfiles];
  }

  List<ResonateSoundProfile> get allSoundProfiles => [
        ...builtInSoundProfiles,
        ...customSoundProfiles,
      ];

  List<String> get categories {
    final set = <String>{};
    for (final p in allPresets) {
      set.add(p.category);
    }
    return set.toList();
  }

  List<EqualizerPreset> presetsInCategory(String category) =>
      allPresets.where((p) => p.category == category).toList();

  /// Re-bind when MusicProvider switches active engine (A/B).
  void attachHardware({
    dynamic equalizer,
    dynamic loudnessEnhancer,
  }) {
    _androidEqualizer = equalizer;
    _loudnessEnhancer = loudnessEnhancer;
    if (_hardwareBound) unawaited(_reloadHardwareAndApply());
  }

  Future<void> _reloadHardwareAndApply() async {
    await _loadHardwareBands();
    await _pushToHardware(priority: PlaybackControlPriority.background);
    await _applyPreamp(priority: PlaybackControlPriority.background);
    notifyListeners();
  }

  bool _hardwareBound = false;
  late final Future<void> ready;
  int _leanRequestRevision = 0;
  int _manualPresetRevision = 0;

  /// Expands legacy ten-band curves and validates against the current studio grid.
  static List<double> normalizePresetGains(List<double> gains) {
    if (gains.length != 10 && gains.length != studioFrequencies.length) {
      throw FormatException(
        'Expected 10 legacy bands or ${studioFrequencies.length} studio bands.',
      );
    }
    if (gains.any((gain) => !gain.isFinite || gain < studioMinDb || gain > studioMaxDb)) {
      throw FormatException('Preset gains must be finite values from -12 to +12 dB.');
    }
    return expandGainsToStudio(gains);
  }

  /// Resolves a preset by its stable display name.
  /// Catalog names are kept unique, so a tap always maps to one curve.
  static EqualizerPreset? resolvePresetByName(
    String name, {
    Iterable<EqualizerPreset> custom = const [],
  }) {
    for (final candidate in [...builtInPresets, ...resonatePresets, ...custom]) {
      if (candidate.name == name) return candidate;
    }
    return null;
  }

  /// Returns a stable, unique custom name without shadowing a built-in profile.
  static String uniqueCustomPresetName(
    String requested, {
    Iterable<EqualizerPreset> existingCustomPresets = const [],
    String? replacingName,
  }) {
    final base = requested.trim();
    if (base.isEmpty) return '';
    final occupied = <String>{
      ...builtInPresets.map((item) => item.name.toLowerCase()),
      ...resonatePresets.map((item) => item.name.toLowerCase()),
      ...advancedSoundProfileCatalog.map((item) => item.name.toLowerCase()),
      ...existingCustomPresets
          .where((item) => item.name != replacingName)
          .map((item) => item.name.toLowerCase()),
    };
    if (!occupied.contains(base.toLowerCase())) return base;
    var candidate = '$base (Custom)';
    var suffix = 2;
    while (occupied.contains(candidate.toLowerCase())) {
      candidate = '$base (Custom $suffix)';
      suffix++;
    }
    return candidate;
  }

  /// Sound profiles may tune limiter parameters, but the on/off decision is
  /// a user-owned control. Applying a profile must never silently re-enable it.
  @visibleForTesting
  static DspSettings preserveManualLimiterPreference({
    required DspSettings profileSettings,
    required DspSettings currentSettings,
  }) => profileSettings.copyWith(
        limiterEnabled: currentSettings.limiterEnabled,
      );

  @visibleForTesting
  static bool shouldUsePresetFallback({required bool hasSavedStudioCurve}) =>
      !hasSavedStudioCurve;

  /// Re-read and apply the canonical persisted DSP profile after recovery.
  /// This synchronizes the live provider and native engine without a restart.
  Future<void> reloadFromSavedSettings() => _initialize();

  Future<void> _initialize() async {
    try {
      // Do NOT await legacy hardware equalizer.parameters here. That completer finishes
      // at first play and then setEnabled/setGain races session attach.
      final prefs = await SharedPreferences.getInstance();
      final canonical = await DspSettings.load();
      isEnabled = canonical.eqEnabled;
      preset = canonical.preset;
      await _loadBtProfiles();
      _nativeDspEnabled = true;
      isEnabled = true;
      await prefs.setBool('equalizer_native_dsp', true);
      await DspSettings.update((settings) => settings.copyWith(masterEnabled: true, eqEnabled: true));
      preamp = canonical.preampDb;
      autoEqHeadroom = canonical.autoEqHeadroom;
      final restoredParametric = canonical.parametricEqBands;
      if (restoredParametric.isNotEmpty) {
        parametricEqBands = List<ParametricEqBand>.generate(
          studioBands.length,
          (index) => index < restoredParametric.length
              ? restoredParametric[index].copyWith()
              : ParametricEqBand(
                  frequencyHz: studioBands[index].frequencyHz,
                  gainDb: studioBands[index].gainDb,
                  q: 4.3,
                  type: 0,
                ),
          growable: true,
        );
        for (var i = 0; i < studioBands.length; i++) {
          final band = parametricEqBands[i];
          studioBands[i]
            ..frequencyHz = band.frequencyHz
            ..label = _labelForFrequency(band.frequencyHz)
            ..gainDb = band.gainDb;
        }
      } else {
        parametricEqBands = <ParametricEqBand>[];
      }
      await _loadCustomPresets(prefs);
      await _loadCustomSoundProfiles(prefs);

      // Canonical parametric data is already the complete studio curve.
      // Only consult the legacy per-band preferences when neither canonical
      // parametric nor canonical graphic-EQ values are available.
      var restoredStudio = restoredParametric.isNotEmpty;
      if (canonical.eqBandGainsDb.length == studioBands.length) {
        for (var i = 0; i < studioBands.length; i++) {
          studioBands[i].gainDb = canonical.eqBandGainsDb[i];
        }
        restoredStudio = true;
      } else if (!restoredStudio) {
        for (var i = 0; i < studioBands.length; i++) {
          final v = prefs.getDouble('eq_studio_band_$i');
          if (v != null) {
            studioBands[i].gainDb = v.clamp(studioMinDb, studioMaxDb);
            restoredStudio = true;
          }
        }
      }
      // The canonical snapshot is authoritative when it contains a saved
      // curve. Resolve a catalogue preset only for legacy installs that have
      // neither canonical nor mirrored studio-band values. Re-applying a
      // built-in preset here used to overwrite an imported custom variation
      // whenever its display name matched a built-in profile.
      if (shouldUsePresetFallback(hasSavedStudioCurve: restoredStudio) &&
          preset != 'Custom') {
        final match = allPresets.where((p) => p.name == preset);
        if (match.isNotEmpty) _applyStudioGains(match.first.gains);
      }

      for (final b in studioBands) {
        bands[b.label] = b.gainDb;
      }
      // Restore the full active native profile immediately. These registry
      // calls update sticky state even if playback has not created a sink yet.
      await _applyPreamp(priority: PlaybackControlPriority.background);
      await _pushLiveDspCurve(
        settings: canonical,
        priority: PlaybackControlPriority.background,
      );
      final sessionId = _music?.activeAudioSessionId;
      if (sessionId != null && sessionId > 0) {
        unawaited(attachNativeSession(sessionId));
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Equalizer initialization failed: $e');
    }
  }

  Future<void> _bindHardwareAfterPlayback() async {
    if (_hardwareBound) return;
    _hardwareBound = true;
    try {
      await _loadHardwareBands();
      // Hardware EQ is no longer part of the active audio path. Keep its
      // parameters available for capability/UI inspection only.
      // Hardware binding is observational only. The active studio curve
      // already lives in the canonical DSP snapshot; re-applying a named
      // catalogue preset here would overwrite imported/custom variations.
      await _pushToHardware(priority: PlaybackControlPriority.background);
      await _applyPreamp(priority: PlaybackControlPriority.background);
      await _pushLiveDspCurve(priority: PlaybackControlPriority.background);
      debugPrint('EQ re-applied after hardware bind preset=$preset preamp=$preamp');
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('equalizer_enabled', true);
        await prefs.setString('equalizer_preset', preset);
      } catch (_) {}
      notifyListeners();
    } catch (e) {
      debugPrint('deferred hardware EQ bind failed: $e');
      _hardwareBound = false;
    }
  }

  Future<void> _loadHardwareBands() async {
    bandStates.clear();
    if (_androidEqualizer == null) return;
    try {
      final parameters = await _androidEqualizer!.parameters;
      bandStates.addAll(parameters.bands.map(
        (band) => EqualizerBandState(
          index: band.index,
          centerFrequency: band.centerFrequency,
          minGain: parameters.minDecibels,
          maxGain: parameters.maxDecibels,
          gain: band.gain,
        ),
      ));
    } catch (e) {
      debugPrint('hardware EQ load failed: $e');
    }
  }

  String _labelForFrequency(double hz) {
    if (hz >= 1000) {
      final khz = hz / 1000.0;
      return khz >= 10 ? '${khz.toStringAsFixed(0)}kHz' : '${khz.toStringAsFixed(1)}kHz';
    }
    return '${hz.round()}Hz';
  }

  /// Map studio gains through the Resonate DSP engine onto hardware centers.
  /// Uses cascaded peaking response (original Resonate model), not a copy of
  /// another app's curve.
  List<double> mapStudioToHardware(List<double> studioGains) {
    if (bandStates.isEmpty) return const [];
    _dspPipeline.updateStudioGains(studioGains);
    final centers = bandStates.map((b) => b.centerFrequency).toList();
    final targets = _dspPipeline.hardwareTargets(centers);
    return [
      for (var i = 0; i < targets.length; i++)
        targets[i].clamp(bandStates[i].minGain, bandStates[i].maxGain).toDouble(),
    ];
  }

  /// User-facing name for the in-house engine (never "unknown").
  String get dspEngineId => 'Resonate DSP Engine';
  /// Technical id for diagnostics / logs.
  String get dspEngineTechnicalId => ResonateNativeDspBridge.available
      ? ResonateNativeDspBridge.engineLabel
      : _dspPipeline.id;
  bool get nativeDspActive => ResonateNativeDspBridge.available;
  int get nativeDspBandCount => ResonateNativeDspBridge.lastBandCount ?? 0;

  /// Push the studio curve to the mature live DSP engine.
  ///
  /// The native DSP processor is the single audio-path owner for EQ. Android's
  /// device Equalizer/DynamicsProcessing APIs are intentionally not written here;
  /// doing so would stack a second EQ on the same PCM stream.
  List<ParametricEqBand> _effectiveParametricBands() {
    if (parametricEqBands.length == studioBands.length) {
      return parametricEqBands.map((band) => band.copyWith()).toList(growable: false);
    }
    return studioBands.map((band) => ParametricEqBand(
      frequencyHz: band.frequencyHz,
      gainDb: band.gainDb,
      q: 4.3,
      type: 0,
    )).toList(growable: false);
  }

  void _ensureParametricBands() {
    if (parametricEqBands.length == studioBands.length) return;
    parametricEqBands = _effectiveParametricBands().toList(growable: true);
  }

  Future<void> _pushToHardware({
    PlaybackControlPriority priority = PlaybackControlPriority.interactive,
  }) async {
    await _withDspProfileLease(
      operation: 'equalizer_profile',
      priority: priority,
      action: (lease) async {
        if (!_authorizeDspWrite(lease, 'parametric_eq')) return;
        try {
          final filters = _effectiveParametricBands();
          await AudioEffectsBridge.setLiveDspParametricEqBands(
            frequenciesHz: filters.map((band) => band.frequencyHz).toList(),
            gainsDb: filters.map((band) => band.gainDb).toList(),
            qs: filters.map((band) => band.q).toList(),
            types: filters.map((band) => band.type).toList(),
            enabled: true,
          );
        } catch (e) {
          debugPrint('live DSP EQ push failed: $e');
        }
      },
    );
  }

  Future<void> _withDspProfileLease({
    required String operation,
    required PlaybackControlPriority priority,
    required Future<void> Function(PlaybackControlLease? lease) action,
  }) async {
    final arbiter = _music?.playbackControlArbiter;
    if (arbiter == null) {
      await action(null);
      return;
    }
    final lease = await arbiter.acquire(
      owner: 'dsp_profile_${priority.name}',
      priority: priority,
    );
    if (lease == null) return;
    try {
      if (!lease.authorizeWrite(operation)) return;
      await action(lease);
    } finally {
      await lease.release();
    }
  }

  bool _authorizeDspWrite(PlaybackControlLease? lease, String operation) =>
      lease == null || lease.authorizeWrite(operation);

  Future<void> setParametricEqBands(
    List<ParametricEqBand> filters, {
    bool markCustom = true,
  }) async {
    if (filters.length != studioBands.length) return;
    final safe = filters.map((band) => band.copyWith()).toList(growable: true);
    if (markCustom) _manualPresetRevision++;
    parametricEqBands = safe;
    for (var i = 0; i < safe.length; i++) {
      studioBands[i]
        ..frequencyHz = safe[i].frequencyHz
        ..label = _labelForFrequency(safe[i].frequencyHz)
        ..gainDb = safe[i].gainDb;
      bands[studioBands[i].label] = safe[i].gainDb;
    }
    if (markCustom) preset = 'Custom';
    await _pushToHardware();
    await _applyPreamp();
    await _save();
    notifyListeners();
  }

  Future<void> setParametricEqBand(int index, ParametricEqBand band) async {
    if (index < 0 || index >= studioBands.length) return;
    _manualPresetRevision++;
    _ensureParametricBands();
    final safe = band.copyWith();
    parametricEqBands[index] = safe;
    studioBands[index]
      ..frequencyHz = safe.frequencyHz
      ..label = _labelForFrequency(safe.frequencyHz)
      ..gainDb = safe.gainDb;
    bands[studioBands[index].label] = safe.gainDb;
    preset = 'Custom';
    await _pushToHardware();
    await _applyPreamp();
    await _save();
    notifyListeners();
  }

  /// Refresh native Resonate DSP status for the active Android playback session.
  /// The PCM processor itself is injected into each Media3 deck's audio sink.
  Future<void> attachNativeSession(int sessionId) async {
    // Always attach Resonate DSP to each active Android playback session.
    try {
      final ok = await ResonateNativeDspBridge.attachSession(sessionId);
      if (ok) {
        await _pushToHardware(priority: PlaybackControlPriority.background);
        notifyListeners();
      }
    } catch (e, st) {
      debugPrint('attachNativeSession failed: $e');
      debugPrint('$st');
      // Keep playback fail-open; native sink processors remain pass-through
      // if unavailable. Never rethrow across the Flutter activity boundary.
    }
  }

  Future<void> _applyPreamp({
    PlaybackControlPriority priority = PlaybackControlPriority.interactive,
  }) async {
    // Mature DSP owns EQ preamp/DVC. Do not mirror it into player volume or
    // Android LoudnessEnhancer, otherwise the same gain is applied twice.
    final peakBandBoost = studioBands.isEmpty
        ? 0.0
        : studioBands.map((band) => band.gainDb).fold<double>(0.0, (peak, gain) => math.max(peak, gain).toDouble());
    final requestedPreamp = autoEqHeadroom
        ? math.min(preamp, preamp - math.max(0.0, peakBandBoost))
        : preamp;
    final effective = requestedPreamp.clamp(-6.0, 6.0).toDouble();
    await _withDspProfileLease(
      operation: 'equalizer_preamp',
      priority: priority,
      action: (lease) async {
        if (!_authorizeDspWrite(lease, 'preamp')) return;
        try {
          await AudioEffectsBridge.setLiveDspPreampDb(effective);
        } catch (e) {
          debugPrint('live DSP preamp push failed: $e');
        }
        if (!_authorizeDspWrite(lease, 'disable_legacy_loudness')) return;
        if (_loudnessEnhancer != null) {
          try {
            await _loudnessEnhancer!.setTargetGain(0);
            await _loudnessEnhancer!.setEnabled(false);
          } catch (_) {}
        }
      },
    );
  }

  void _syncParametricGainsFromStudio() {
    if (parametricEqBands.length != studioBands.length) return;
    for (var i = 0; i < studioBands.length; i++) {
      parametricEqBands[i] = parametricEqBands[i].copyWith(
        gainDb: studioBands[i].gainDb,
      );
    }
  }

  void _applyStudioGains(List<double> gains) {
    final expanded = expandGainsToStudio(gains);
    for (var i = 0; i < studioBands.length; i++) {
      final g = i < expanded.length ? expanded[i] : 0.0;
      studioBands[i].gainDb = g.clamp(studioMinDb, studioMaxDb);
      bands[studioBands[i].label] = studioBands[i].gainDb;
    }
    _syncParametricGainsFromStudio();
  }


  /// Updates Psychic-owned adaptive DSP controls in the canonical settings
  /// snapshot, then pushes the same snapshot to every registered A/B engine.
  /// This does not change the manual limiter enable preference.
  Future<void> updatePsychicAdaptiveControls({
    bool? autoPreampEnabled,
    bool? autoVirtualBassEnabled,
    bool? silenceHygieneEnabled,
    bool? autoBassEnabled,
    bool? autoGainEnabled,
  }) async {
    await DspSettings.update((current) => current.copyWith(
      autoPreampEnabled: autoPreampEnabled,
      autoVirtualBassEnabled: autoVirtualBassEnabled,
      silenceHygieneEnabled: silenceHygieneEnabled,
      autoBassEnabled: autoBassEnabled,
      autoGainEnabled: autoGainEnabled,
    ));
    final updated = await DspSettings.load();
    await _pushLiveDspCurve(
      settings: updated,
      priority: PlaybackControlPriority.interactive,
    );
    notifyListeners();
  }

  Future<void> _pushLiveDspCurve({
    DspSettings? settings,
    PlaybackControlPriority priority = PlaybackControlPriority.background,
  }) async {
    await _withDspProfileLease(
      operation: 'dsp_profile_curve',
      priority: priority,
      action: (lease) async {
        try {
          final canonical = settings ?? await DspSettings.load();
          final filters = _effectiveParametricBands();
          if (!_authorizeDspWrite(lease, 'enable_dsp')) return;
          await ResonateNativeDspBridge.setEnabled(true);
          if (!_authorizeDspWrite(lease, 'parametric_eq')) return;
          await AudioEffectsBridge.setLiveDspParametricEqBands(
            frequenciesHz: filters.map((band) => band.frequencyHz).toList(),
            gainsDb: filters.map((band) => band.gainDb).toList(),
            qs: filters.map((band) => band.q).toList(),
            types: filters.map((band) => band.type).toList(),
            enabled: true,
          );
          if (!_authorizeDspWrite(lease, 'dvc')) return;
          await AudioEffectsBridge.setLiveDspDvc(
            enabled: canonical.dvcEnabled,
            db: canonical.dvcDb,
            smoothing: canonical.dvcSmoothing,
            smoothingMs: canonical.dvcSmoothingMs,
          );
          if (!_authorizeDspWrite(lease, 'limiter_config')) return;
          await AudioEffectsBridge.setLiveDspLimiterConfig(
            enabled: canonical.limiterEnabled,
            mode: canonical.limiterMode,
            thresholdDb: canonical.limiterThresholdDb,
            releaseMs: canonical.limiterReleaseMs,
            attackMs: canonical.limiterAttackMs,
            lookaheadMs: canonical.limiterLookaheadMs,
            kneeDb: canonical.limiterKneeDb,
          );
          if (!_authorizeDspWrite(lease, 'limiter_ceiling')) return;
          await AudioEffectsBridge.setLiveDspLimiterCeiling(
            highDb: canonical.limiterHighCeilingDb,
            lowDb: canonical.limiterLowCeilingDb,
          );
          if (!_authorizeDspWrite(lease, 'crossover')) return;
          await AudioEffectsBridge.setLiveDspCrossoverHz(canonical.crossoverHz);
          if (!_authorizeDspWrite(lease, 'dither')) return;
          await AudioEffectsBridge.setLiveDspDither(
            enabled: canonical.ditherEnabled,
            mode: canonical.ditherMode,
          );
          if (!_authorizeDspWrite(lease, 'intelligence_config')) return;
          await AudioEffectsBridge.setLiveDspIntelligenceConfig(
            bassWeight: canonical.headroomBassWeight,
            preampWeight: canonical.headroomPreampWeight,
            gainWeight: canonical.headroomGainWeight,
            autoPreampEnabled: canonical.autoPreampEnabled,
            autoPreampTargetDb: canonical.autoPreampTargetDb,
            autoVirtualBassEnabled: canonical.autoVirtualBassEnabled,
            autoVirtualBassTarget: canonical.autoVirtualBassTarget,
            silenceHygieneEnabled: canonical.silenceHygieneEnabled,
            silenceThresholdDb: canonical.silenceThresholdDb,
            silenceHoldMs: canonical.silenceHoldMs,
          );
          if (!_authorizeDspWrite(lease, 'auto_dynamics_config')) return;
          await AudioEffectsBridge.setLiveDspAutoDynamicsConfig(
            autoBassEnabled: canonical.autoBassEnabled,
            autoBassTargetDb: canonical.autoBassTargetDb,
            autoBassMarginDb: canonical.autoBassMarginDb,
            autoBassFreqHz: canonical.autoBassFreqHz,
            autoGainEnabled: canonical.autoGainEnabled,
            autoGainTargetRmsDb: canonical.autoGainTargetRmsDb,
            autoGainBiasDb: canonical.autoGainBiasDb,
            autoGainMaxBoostDb: canonical.autoGainMaxBoostDb,
            autoGainMaxCutDb: canonical.autoGainMaxCutDb,
            autoGainWindowMs: canonical.autoGainWindowMs,
          );

          // _applyPreamp() owns the effective gain, including automatic headroom.
          final route = AudioOutputRouteService.instance;
          await syncSpeakerPolicy(
            needsSpeakerProtection: route.needsSpeakerProtection,
            virtualBassAmount: route.suggestedVirtualBass,
            route: route.route,
            lease: lease,
          );
        } catch (e) {
          debugPrint('pushLiveDspCurve failed: $e');
        }
      },
    );
  }

  Future<void> setStudioBandGain(int index, double gainDb) async {
    if (index < 0 || index >= studioBands.length) return;
    _manualPresetRevision++;
    studioBands[index].gainDb = gainDb.clamp(studioMinDb, studioMaxDb);
    _ensureParametricBands();
    final existingFilter = parametricEqBands[index];
    parametricEqBands[index] = existingFilter.copyWith(
      gainDb: studioBands[index].gainDb,
      // The graphic EQ gain slider cannot alter a low/high-pass response;
      // convert that band back to a peak filter so the visible control works.
      type: existingFilter.type >= 3 ? 0 : existingFilter.type,
      q: existingFilter.type >= 3 ? 4.3 : existingFilter.q,
    );
    bands[studioBands[index].label] = studioBands[index].gainDb;
    preset = 'Custom';
    await _pushToHardware();
    await _applyPreamp();
    await _save();
    notifyListeners();
  }

  /// Legacy API used by older screens.
  Future<void> setBandGain(int index, double gain) async {
    // If callers pass hardware index, approximate nearest studio band.
    if (hasHardwareEq && index < bandStates.length) {
      final hz = bandStates[index].centerFrequency;
      var best = 0;
      var bestDist = double.infinity;
      for (var i = 0; i < studioBands.length; i++) {
        final d = (studioBands[i].frequencyHz - hz).abs();
        if (d < bestDist) {
          bestDist = d;
          best = i;
        }
      }
      await setStudioBandGain(best, gain);
      return;
    }
    await setStudioBandGain(index, gain);
  }

  Future<void> setGain(String band, double gain) async {
    for (final item in studioBands) {
      if (item.label == band) {
        await setStudioBandGain(item.index, gain);
        return;
      }
    }
  }

  Future<void> setEnabled(bool value) async {
    // Keep the API for compatibility, but EQ remains part of the always-on chain.
    isEnabled = true;
    // The mature live DSP is the authoritative EQ processor. The Android
    // Equalizer remains only as a read-only capability mirror for legacy UI.
    await _pushToHardware();
    await _applyPreamp();
    await _save();
    notifyListeners();
  }

  Future<void> setPreamp(double value) async {
    preamp = value.clamp(-6.0, 6.0).toDouble();
    await _applyPreamp();
    await _save();
    notifyListeners();
  }

  Future<void> setAutoEqHeadroom(bool value) async {
    autoEqHeadroom = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('equalizer_auto_headroom', value);
    } catch (_) {}
    await _applyPreamp();
    // Persist through the canonical model as well as the legacy mirror.
    // Otherwise a restart restores the previous headroom setting.
    await _save();
    notifyListeners();
  }

  Future<void> applyPreset(String name, {bool persistSelection = true}) async {
    // Resolve the exact catalog entry before mutating anything. An unknown or
    // stale name must not silently flatten the curve while keeping that label.
    final found = resolvePresetByName(name, custom: customPresets);
    if (found == null) {
      debugPrint('Ignoring unknown EQ preset: $name');
      return;
    }
    if (persistSelection) _manualPresetRevision++;
    _applyStudioGains(found.gains);
    if (persistSelection) {
      preset = name;
      await _save();
    }
    await _pushToHardware();
    await _applyPreamp();
    notifyListeners();
  }

  Future<void> resetToFlat() => applyPreset('Flat');

  /// Return the editable studio curve to neutral without selecting a preset.
  Future<void> resetStudioBandsToNeutral() async {
    _manualPresetRevision++;
    for (final band in studioBands) {
      band.gainDb = 0.0;
      bands[band.label] = 0.0;
    }
    _syncParametricGainsFromStudio();
    preset = 'Custom';
    await _save();
    await _pushToHardware();
    await _applyPreamp();
    notifyListeners();
  }

  Future<String?> saveCustomPreset(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final replacingExisting = customPresets.any((item) => item.name == trimmed);
    final uniqueName = uniqueCustomPresetName(
      trimmed,
      existingCustomPresets: customPresets,
      replacingName: replacingExisting ? trimmed : null,
    );
    final gains = studioBands.map((b) => b.gainDb).toList();
    customPresets.removeWhere((item) => item.name == trimmed);
    customPresets.add(EqualizerPreset(
      name: uniqueName,
      category: 'Custom',
      gains: gains,
      isCustom: true,
    ));
    _manualPresetRevision++;
    preset = uniqueName;
    await _saveCustomPresets();
    await _save();
    notifyListeners();
    return uniqueName;
  }

  Future<void> deleteCustomPreset(String name) async {
    customPresets.removeWhere((p) => p.name == name);
    customSoundProfiles.removeWhere((profile) => profile.name == name);
    if (preset == name) preset = 'Custom';
    await _saveCustomPresets();
    await _saveCustomSoundProfiles();
    await _save();
    notifyListeners();
  }

  /// Save the current complete DSP state as a user-owned sound profile.
  /// The legacy EQ-only preset remains available for older import/export flows.
  Future<String?> saveCustomSoundProfile(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length > 64) {
      throw const FormatException('Profile names must be 64 characters or fewer.');
    }
    final builtInNames = builtInSoundProfiles
        .map((profile) => profile.name.toLowerCase())
        .toSet();
    var uniqueName = trimmed;
    if (builtInNames.contains(uniqueName.toLowerCase())) {
      var suffix = 2;
      do {
        final marker = ' (Custom $suffix)';
        uniqueName = '${trimmed.substring(0, math.max(1, 64 - marker.length)).trimRight()}$marker';
        suffix++;
      } while (builtInNames.contains(uniqueName.toLowerCase()));
    }

    final existingIndex = customSoundProfiles.indexWhere(
      (profile) => profile.name.toLowerCase() == uniqueName.toLowerCase(),
    );
    final existing = existingIndex >= 0 ? customSoundProfiles[existingIndex] : null;
    await _save();
    final current = await DspSettings.load();
    final snapshot = current.copyWith(
      masterEnabled: true,
      eqEnabled: true,
      preset: uniqueName,
      eqBandGainsDb: studioBands.map((band) => band.gainDb).toList(),
      parametricEqBands: _effectiveParametricBands(),
    );
    final slug = uniqueName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    var profileId = existing?.id ?? 'custom:$slug';
    var idSuffix = 2;
    while (existing == null &&
        customSoundProfiles.any((profile) => profile.id == profileId)) {
      profileId = 'custom:$slug-$idSuffix';
      idSuffix++;
    }
    final profile = ResonateSoundProfile(
      id: profileId,
      name: uniqueName,
      description: existing?.description ?? 'User-created complete Resonate DSP configuration.',
      category: 'Custom',
      settings: snapshot,
    );
    if (existingIndex >= 0) {
      customSoundProfiles[existingIndex] = profile;
    } else {
      customSoundProfiles.add(profile);
    }
    await _saveCustomSoundProfiles();
    notifyListeners();
    return uniqueName;
  }

  /// Exports complete user-created profiles. Built-in profiles remain part of
  /// the app catalog and are not duplicated into personal backups.
  String exportSoundProfilesJson() {
    if (customSoundProfiles.isEmpty) {
      throw StateError('There are no custom sound profiles to export yet.');
    }
    return const JsonEncoder.withIndent('  ').convert({
      'format': 'resonate-sound-profiles',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'profiles': customSoundProfiles.map((profile) => profile.toJson()).toList(),
    });
  }

  /// Validates the entire bundle before writing anything. Name collisions are
  /// preserved as distinct profiles with an "(Imported)" suffix.
  Future<int> importSoundProfilesJson(String source) async {
    if (source.length > 1024 * 1024) {
      throw const FormatException('Sound profile files must be smaller than 1 MB.');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const FormatException('This file is not valid JSON.');
    }
    if (decoded is! Map) {
      throw const FormatException('Expected a Resonate sound profile bundle.');
    }
    final bundle = Map<String, dynamic>.from(decoded);
    final rawProfiles = bundle['profiles'];
    if (bundle['format'] != 'resonate-sound-profiles' ||
        bundle['version'] != 1 ||
        rawProfiles is! List ||
        rawProfiles.isEmpty ||
        rawProfiles.length > 100) {
      throw const FormatException('Unsupported or empty Resonate sound profile bundle.');
    }

    // Parse and validate every item before mutating the in-memory catalog.
    final incoming = <ResonateSoundProfile>[];
    for (final item in rawProfiles) {
      if (item is! Map) {
        throw const FormatException('A sound profile entry is malformed.');
      }
      final profile = ResonateSoundProfile.fromJson(Map<String, dynamic>.from(item));
      if (profile.name.length > 64 || profile.description.length > 280 ||
          profile.settings.eqBandGainsDb.length > studioBands.length ||
          profile.settings.parametricEqBands.length > studioBands.length) {
        throw const FormatException('A sound profile exceeds supported field limits.');
      }
      incoming.add(profile);
    }

    final occupied = <String>{
      ...builtInSoundProfiles.map((profile) => profile.name.toLowerCase()),
      ...customSoundProfiles.map((profile) => profile.name.toLowerCase()),
    };
    final staged = <ResonateSoundProfile>[];
    final occupiedIds = customSoundProfiles.map((profile) => profile.id).toSet();
    for (final profile in incoming) {
      final baseName = profile.name.trim();
      var name = baseName;
      var suffix = 1;
      while (occupied.contains(name.toLowerCase())) {
        final marker = suffix == 1 ? ' (Imported)' : ' (Imported $suffix)';
        name = '${baseName.substring(0, math.max(1, 64 - marker.length)).trimRight()}$marker';
        suffix++;
      }
      occupied.add(name.toLowerCase());
      final slug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
      var profileId = 'custom:$slug';
      var idSuffix = 2;
      while (occupiedIds.contains(profileId)) {
        profileId = 'custom:$slug-$idSuffix';
        idSuffix++;
      }
      occupiedIds.add(profileId);
      staged.add(ResonateSoundProfile(
        id: profileId,
        name: name,
        description: profile.description,
        category: 'Custom',
        settings: profile.settings.copyWith(preset: name),
      ));
    }

    customSoundProfiles.addAll(staged);
    await _saveCustomSoundProfiles();
    notifyListeners();
    return staged.length;
  }

  /// Apply one complete profile snapshot. Route-based speaker protection still
  /// takes precedence over profile preferences for safe device operation.
  Future<void> applySoundProfile(ResonateSoundProfile profile) async {
    final source = profile.settings;
    // The profile may supply limiter character/threshold values, but the
    // enable switch remains the listener's explicit choice across profiles.
    final currentSettings = await DspSettings.load();
    final profileWithManualLimiter = preserveManualLimiterPreference(
      profileSettings: source,
      currentSettings: currentSettings,
    );
    final filters = source.parametricEqBands.length == studioBands.length
        ? source.parametricEqBands.map((band) => band.copyWith()).toList(growable: true)
        : <ParametricEqBand>[
            for (var i = 0; i < studioBands.length; i++)
              ParametricEqBand(
                frequencyHz: studioFrequencies[i],
                gainDb: i < source.eqBandGainsDb.length ? source.eqBandGainsDb[i] : 0,
                q: 4.3,
                type: 0,
              ),
          ];
    final gains = filters.map((band) => band.gainDb).toList(growable: false);
    final snapshot = profileWithManualLimiter.copyWith(
      masterEnabled: true,
      eqEnabled: true,
      preset: profile.name,
      eqBandGainsDb: gains,
      parametricEqBands: filters,
    );

    _manualPresetRevision++;
    preset = profile.name;
    preamp = snapshot.preampDb;
    autoEqHeadroom = snapshot.autoEqHeadroom;
    parametricEqBands = filters;
    for (var i = 0; i < studioBands.length; i++) {
      final band = filters[i];
      studioBands[i]
        ..frequencyHz = band.frequencyHz
        ..label = _labelForFrequency(band.frequencyHz)
        ..gainDb = band.gainDb;
      bands[studioBands[i].label] = band.gainDb;
    }

    // Persist before pushing to the sticky native registry, so new A/B
    // processors inherit the same complete snapshot.
    await DspSettings.save(snapshot);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('equalizer_enabled', true);
    await prefs.setString('equalizer_preset', profile.name);
    await prefs.setDouble('equalizer_preamp', preamp);
    for (var i = 0; i < studioBands.length; i++) {
      await prefs.setDouble('eq_studio_band_$i', studioBands[i].gainDb);
    }
    await _pushToHardware();
    await _applyPreamp();
    await _pushLiveDspCurve(
      settings: snapshot,
      priority: PlaybackControlPriority.interactive,
    );
    notifyListeners();
  }

  Future<void> deleteCustomSoundProfile(String id) async {
    customSoundProfiles.removeWhere((profile) => profile.id == id);
    await _saveCustomSoundProfiles();
    notifyListeners();
  }

  /// Portable, versioned JSON backup for user EQ presets.
  String exportPresetsJson() {
    final presetsToExport = List<EqualizerPreset>.from(customPresets);
    if (presetsToExport.isEmpty) {
      presetsToExport.add(EqualizerPreset(
        name: preset.trim().isEmpty ? 'My EQ' : preset,
        category: 'Imported',
        gains: studioBands.map((band) => band.gainDb).toList(),
        isCustom: true,
      ));
    }
    return const JsonEncoder.withIndent('  ').convert({
      'format': 'resonate-eq-presets',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'presets': presetsToExport.map((item) => item.toJson()).toList(),
    });
  }

  /// Validates the complete bundle before changing saved presets.
  /// Returns the number of presets imported.
  Future<int> importPresetsJson(String source) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const FormatException('This file is not valid JSON.');
    }
    if (decoded is! Map) {
      throw const FormatException('Expected a Resonate EQ preset bundle.');
    }
    final bundle = Map<String, dynamic>.from(decoded);
    if (bundle['format'] != 'resonate-eq-presets' ||
        bundle['version'] != 1 ||
        bundle['presets'] is! List) {
      throw const FormatException(
        'Unsupported preset file. Choose a Resonate EQ preset JSON export.',
      );
    }

    final incoming = <EqualizerPreset>[];
    for (final item in bundle['presets'] as List) {
      if (item is! Map) {
        throw const FormatException('A preset entry is malformed.');
      }
      final raw = Map<String, dynamic>.from(item);
      final name = raw['name'];
      final category = raw['category'];
      final rawGains = raw['gains'];
      if (name is! String || name.trim().isEmpty || name.length > 64 ||
          category is! String || category.trim().isEmpty ||
          rawGains is! List ||
          (rawGains.length != 10 && rawGains.length != studioBands.length)) {
        throw FormatException(
          'Each preset needs a name, category, and either 10 legacy bands or ${studioBands.length} studio bands.',
        );
      }
      final rawValues = <double>[];
      for (final value in rawGains) {
        if (value is! num || !value.toDouble().isFinite) {
          throw const FormatException('Preset gains must be finite numbers.');
        }
        final gain = value.toDouble();
        if (gain < studioMinDb || gain > studioMaxDb) {
          throw FormatException(
            'Preset "$name" contains a gain outside '
            '${studioMinDb.toStringAsFixed(0)} to ${studioMaxDb.toStringAsFixed(0)} dB.',
          );
        }
        rawValues.add(gain);
      }
      incoming.add(EqualizerPreset(
        name: name.trim(),
        category: 'Custom',
        gains: normalizePresetGains(rawValues),
        isCustom: true,
      ));
    }
    if (incoming.isEmpty) {
      throw const FormatException('The file contains no presets to import.');
    }

    final occupied = <String>{
      ...builtInPresets.map((p) => p.name.toLowerCase()),
      ...resonatePresets.map((p) => p.name.toLowerCase()),
      ...customPresets.map((p) => p.name.toLowerCase()),
    };
    var imported = 0;
    for (final item in incoming) {
      var candidate = item.name;
      var suffix = 2;
      while (occupied.contains(candidate.toLowerCase())) {
        candidate = '${item.name} (Imported${suffix == 2 ? '' : ' $suffix'})';
        suffix++;
      }
      occupied.add(candidate.toLowerCase());
      customPresets.add(EqualizerPreset(
        name: candidate,
        category: 'Custom',
        gains: List<double>.from(item.gains),
        isCustom: true,
      ));
      imported++;
    }
    await _saveCustomPresets();
    notifyListeners();
    return imported;
  }

  Future<void> _loadCustomPresets(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString('equalizer_custom_presets_v1');
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List<dynamic>;
      final loaded = list
          .whereType<Map>()
          .map((e) => EqualizerPreset.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      customPresets = [];
      for (final item in loaded) {
        final safeGains = normalizePresetGains(item.gains);
        final safeName = uniqueCustomPresetName(
          item.name,
          existingCustomPresets: customPresets,
        );
        customPresets.add(EqualizerPreset(
          name: safeName.isEmpty ? 'Custom Preset' : safeName,
          category: 'Custom',
          gains: safeGains,
          isCustom: true,
        ));
      }
      // Persist repairs so names and legacy curve shapes stay stable on restart.
      if (customPresets.length != loaded.length ||
          customPresets.asMap().entries.any((entry) =>
              entry.value.name != loaded[entry.key].name ||
              entry.value.gains.length != loaded[entry.key].gains.length)) {
        await _saveCustomPresets();
      }
    } catch (e) {
      debugPrint('custom presets load failed: $e');
      customPresets = [];
    }
  }

  Future<void> _loadCustomSoundProfiles(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString('resonate_custom_sound_profiles_v1');
      final decoded = raw == null || raw.isEmpty ? const <dynamic>[] : jsonDecode(raw);
      if (decoded is! List) throw const FormatException('Invalid sound profile list.');
      final loaded = <ResonateSoundProfile>[];
      final occupied = builtInSoundProfiles.map((p) => p.name.toLowerCase()).toSet();
      for (final item in decoded) {
        if (item is! Map) continue;
        final profile = ResonateSoundProfile.fromJson(Map<String, dynamic>.from(item));
        if (profile.isBuiltIn || occupied.contains(profile.name.toLowerCase())) continue;
        occupied.add(profile.name.toLowerCase());
        loaded.add(ResonateSoundProfile(
          id: profile.id,
          name: profile.name,
          description: profile.description,
          category: 'Custom',
          settings: profile.settings,
        ));
      }

      // Migrate older EQ-only custom presets without discarding the rest of
      // the user's current DSP configuration. Their old curves become the EQ
      // stage of a complete profile; all other stages retain current values.
      final current = await DspSettings.load();
      for (final legacy in customPresets) {
        if (occupied.contains(legacy.name.toLowerCase())) continue;
        final gains = normalizePresetGains(legacy.gains);
        final filters = [
          for (var i = 0; i < studioFrequencies.length; i++)
            ParametricEqBand(
              frequencyHz: studioFrequencies[i],
              gainDb: gains[i],
              q: 4.3,
              type: 0,
            ),
        ];
        final slug = legacy.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
        loaded.add(ResonateSoundProfile(
          id: 'custom:$slug',
          name: legacy.name,
          description: 'Migrated from an earlier EQ-only custom preset.',
          category: 'Custom',
          settings: current.copyWith(
            preset: legacy.name,
            eqBandGainsDb: gains,
            parametricEqBands: filters,
          ),
        ));
        occupied.add(legacy.name.toLowerCase());
      }
      customSoundProfiles = loaded;
      if (raw == null || loaded.length != decoded.length) {
        await _saveCustomSoundProfiles();
      }
    } catch (e) {
      debugPrint('custom sound profiles load failed: $e');
      customSoundProfiles = [];
    }
  }

  Future<void> _saveCustomSoundProfiles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'resonate_custom_sound_profiles_v1',
        jsonEncode(customSoundProfiles.map((profile) => profile.toJson()).toList()),
      );
      BackupChangeTracker.changed();
    } catch (e) {
      debugPrint('custom sound profiles save failed: $e');
    }
  }

  Future<void> _saveCustomPresets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'equalizer_custom_presets_v1',
        jsonEncode(customPresets.map((p) => p.toJson()).toList()),
      );
      BackupChangeTracker.changed();
    } catch (e) {
      debugPrint('custom presets save failed: $e');
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('equalizer_enabled', true);
      await prefs.setString('equalizer_preset', preset);
      await prefs.setDouble('equalizer_preamp', preamp);
      for (var i = 0; i < studioBands.length; i++) {
        await prefs.setDouble('eq_studio_band_$i', studioBands[i].gainDb);
      }
      for (final band in bandStates) {
        await prefs.setDouble('eq_band_${band.index}', band.gain);
      }
      // Keep the versioned canonical snapshot aligned while legacy keys are
      // retained for compatibility during the staged migration.
      await DspSettings.update((canonical) => canonical.copyWith(
        masterEnabled: true,
        eqEnabled: true,
        preset: preset,
        eqBandGainsDb: studioBands.map((band) => band.gainDb).toList(),
        parametricEqBands: _effectiveParametricBands(),
        preampDb: preamp,
        autoEqHeadroom: autoEqHeadroom,
      ));
    } catch (e) {
      debugPrint('equalizer save failed: $e');
    }
  }
}
