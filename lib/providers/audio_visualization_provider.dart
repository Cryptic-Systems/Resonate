import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/audio_effects_bridge.dart';
import '../services/backup_change_tracker.dart';

/// Shared settings and a single low-rate feed for the orb and main visualizer.
class AudioVisualizationProvider extends ChangeNotifier with WidgetsBindingObserver {
  bool enabled = true;
  String visualizationType = 'bars';
  double sensitivity = 0.65;
  double smoothing = 0.55;
  bool showWaveform = true;
  bool showParticles = false;
  bool mirror = false;
  bool reactToBass = true;
  bool orbAudioReactive = true;
  bool smoothAnimation = true;
  double frameRate = 24;
  List<double> frequencies = List<double>.filled(32, 0.0);
  bool _hasReceivedSpectrumSample = false;
  int _captureGeneration = 0;

  /// True only after a non-empty native spectrum sample has arrived for the
  /// current capture generation. A zero-valued sample is still valid silence.
  bool get hasLiveSpectrum => _hasReceivedSpectrumSample &&
      enabled && _playbackActive && _capturePermissionGranted;
  bool get hasVisualizationPermission => _permissionChecked && _capturePermissionGranted;
  bool get isRequestingVisualizationPermission => _permissionRequestInFlight;

  Timer? _captureTimer;
  bool _playbackActive = false;
  bool _captureInFlight = false;
  bool _permissionRequestInFlight = false;
  bool _permissionChecked = false;
  bool _capturePermissionGranted = false;
  bool _disposed = false;
  bool _preferencesLoaded = false;
  Listenable? _playbackListenable;
  VoidCallback? _playbackListener;
  bool Function()? _isPlaybackActive;

  AudioVisualizationProvider() {
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed || state != AppLifecycleState.resumed) return;
    _refreshCaptureAfterResume();
  }

  Future<void> _refreshCaptureAfterResume() async {
    if (!_preferencesLoaded) return;
    // A user may grant or revoke microphone access in Android Settings while
    // Resonate is backgrounded. Re-check without prompting, then restart or
    // stop spectrum capture independently of music playback.
    final granted = await AudioEffectsBridge.hasVisualizationPermission();
    if (_disposed) return;
    _permissionChecked = true;
    _capturePermissionGranted = granted;
    if (granted && _playbackActive) {
      await AudioEffectsBridge.refreshVisualizers();
    }
    if (!_disposed) _syncCapture();
  }

  /// Bind capture lifetime to the actual playback owner. Without this binding,
  /// the native spectrum poller never starts and both visual consumers stay flat.
  void bindPlayback({
    required Listenable listenable,
    required bool Function() isPlaying,
  }) {
    if (identical(_playbackListenable, listenable) &&
        _isPlaybackActive == isPlaying) {
      _syncPlaybackState();
      return;
    }
    if (_playbackListenable != null && _playbackListener != null) {
      _playbackListenable!.removeListener(_playbackListener!);
    }
    _playbackListenable = listenable;
    _isPlaybackActive = isPlaying;
    _playbackListener = _syncPlaybackState;
    listenable.addListener(_playbackListener!);
    _syncPlaybackState();
  }

  void _syncPlaybackState() {
    if (_disposed) return;
    try {
      setPlaybackActive(_isPlaybackActive?.call() ?? false);
    } catch (_) {
      // A transient playback-provider error must not break visualization.
      setPlaybackActive(false);
    }
  }

  void setEnabled(bool value) {
    if (enabled == value) return;
    enabled = value;
    if (!value) {
      _hasReceivedSpectrumSample = false;
      frequencies = List<double>.filled(32, 0.0);
    }
    _save();
    _syncCapture();
    notifyListeners();
  }
  void setVisualizationType(String value) { if (['bars','circular','waveform','dots','wave'].contains(value)) { visualizationType = value; _save(); notifyListeners(); } }
  void setSensitivity(double value) { sensitivity = value.clamp(0.1, 1.0).toDouble(); _save(); notifyListeners(); }
  void setSmoothing(double value) { smoothing = value.clamp(0.0, 1.0).toDouble(); _save(); notifyListeners(); }
  void setShowWaveform(bool value) { showWaveform = value; _save(); notifyListeners(); }
  void setShowParticles(bool value) { showParticles = value; _save(); notifyListeners(); }
  void setMirror(bool value) { mirror = value; _save(); notifyListeners(); }
  void setReactToBass(bool value) { reactToBass = value; _save(); notifyListeners(); }
  void setOrbAudioReactive(bool value) { orbAudioReactive = value; _save(); notifyListeners(); }
  void setSmoothAnimation(bool value) { smoothAnimation = value; _save(); notifyListeners(); }
  void setFrameRate(double value) { frameRate = value.clamp(12, 30).toDouble(); _save(); notifyListeners(); }

  /// Called by the persistent shell orb, so capture continues even when the
  /// Now Playing visualization is not on screen.
  void setPlaybackActive(bool value) {
    if (_playbackActive == value) return;
    _playbackActive = value;
    if (!value) {
      _hasReceivedSpectrumSample = false;
      frequencies = List<double>.filled(32, 0.0);
      notifyListeners();
    }
    _syncCapture();
  }

  void _syncCapture() {
    _captureGeneration++;
    final hadLiveSpectrum = _hasReceivedSpectrumSample;
    final hadLevels = frequencies.any((value) => value != 0.0);
    _hasReceivedSpectrumSample = false;
    frequencies = List<double>.filled(32, 0.0);
    if (hadLiveSpectrum || hadLevels) notifyListeners();
    _captureTimer?.cancel();
    _captureTimer = null;
    if (_disposed || !_preferencesLoaded || !enabled || !_playbackActive) return;
    if (!_permissionChecked) return;
    if (!_capturePermissionGranted) return;
    // 15 Hz channel polling is sufficient for visual response and avoids
    // creating a high-frequency Dart/MethodChannel workload.
    _captureTimer = Timer.periodic(const Duration(milliseconds: 66), (_) => _captureSpectrum());
    _captureSpectrum();
  }

  /// Requests Android playback-spectrum access only after an explicit user action.
  Future<void> requestVisualizationAccess() async {
    if (_permissionRequestInFlight || _capturePermissionGranted) return;
    await _requestCapturePermission();
  }

  Future<void> _refreshPermissionStatus() async {
    final granted = await AudioEffectsBridge.hasVisualizationPermission();
    if (_disposed) return;
    _permissionChecked = true;
    _capturePermissionGranted = granted;
    _syncCapture();
    notifyListeners();
  }

  Future<void> _requestCapturePermission() async {
    _permissionRequestInFlight = true;
    notifyListeners();
    try {
      final granted = await AudioEffectsBridge.requestVisualizationPermission();
      if (_disposed) return;
      _permissionChecked = true;
      _capturePermissionGranted = granted;
      if (granted) {
        await AudioEffectsBridge.refreshVisualizers();
        _syncCapture();
      }
    } catch (_) {
      _permissionChecked = false;
      _capturePermissionGranted = false;
    } finally {
      _permissionRequestInFlight = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _captureSpectrum() async {
    if (_captureInFlight || _disposed || !enabled || !_playbackActive) return;
    final generation = _captureGeneration;
    _captureInFlight = true;
    try {
      final next = await AudioEffectsBridge.getAudioSpectrum();
      // A request may complete after pause, disable, restart or session
      // teardown. Generation fencing also rejects replies from an earlier
      // playback/capture session if playback resumed before they completed.
      if (_disposed || generation != _captureGeneration || !enabled || !_playbackActive) return;
      if (next.isEmpty || !next.any((value) => value.isFinite)) {
        final hadLiveSpectrum = _hasReceivedSpectrumSample;
        final hadLevels = frequencies.any((value) => value != 0.0);
        _hasReceivedSpectrumSample = false;
        if (hadLevels) frequencies = List<double>.filled(32, 0.0);
        if (hadLiveSpectrum || hadLevels) notifyListeners();
        return;
      }
      final availabilityChanged = !_hasReceivedSpectrumSample;
      _hasReceivedSpectrumSample = true;
      final count = next.length < frequencies.length ? next.length : frequencies.length;
      final alpha = 1.0 - smoothing * 0.88;
      final updated = List<double>.filled(32, 0.0);
      var changed = false;
      for (var i = 0; i < count; i++) {
        final sample = next[i].isFinite ? next[i].clamp(0.0, 1.0).toDouble() : 0.0;
        updated[i] = frequencies[i] * (1.0 - alpha) + sample * alpha;
        if ((updated[i] - frequencies[i]).abs() > 0.002) changed = true;
      }
      // Avoid rebuilding both consumers for imperceptible numerical noise.
      if (changed || availabilityChanged) {
        frequencies = updated;
        notifyListeners();
      }
    } catch (_) {
      if (!_disposed && generation == _captureGeneration && _playbackActive) {
        _hasReceivedSpectrumSample = false;
        frequencies = List<double>.filled(32, 0.0);
        notifyListeners();
      }
    } finally {
      _captureInFlight = false;
    }
  }

  Future<void> reset() async {
    enabled = true;
    visualizationType = 'bars';
    sensitivity = 0.65;
    smoothing = 0.55;
    showWaveform = true;
    showParticles = false;
    mirror = false;
    reactToBass = true;
    orbAudioReactive = true;
    smoothAnimation = true;
    frameRate = 24;
    await _save();
    _syncCapture();
    notifyListeners();
  }

  /// Rehydrate visual preferences after a portable settings restore.
  Future<void> reloadFromSavedSettings() => _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled = prefs.getBool('audio_viz_enabled') ?? true;
      visualizationType = prefs.getString('audio_viz_type') ?? 'bars';
      sensitivity = prefs.getDouble('audio_viz_sensitivity') ?? 0.65;
      smoothing = prefs.getDouble('audio_viz_smoothing') ?? 0.55;
      showWaveform = prefs.getBool('audio_viz_waveform') ?? true;
      showParticles = prefs.getBool('audio_viz_particles') ?? false;
      mirror = prefs.getBool('audio_viz_mirror') ?? false;
      reactToBass = prefs.getBool('audio_viz_bass') ?? true;
      orbAudioReactive = prefs.getBool('audio_viz_orb_reactive') ?? true;
      smoothAnimation = prefs.getBool('audio_viz_smooth') ?? true;
      frameRate = (prefs.getDouble('audio_viz_fps') ?? 24).clamp(12, 30).toDouble();
      _preferencesLoaded = true;
      await _refreshPermissionStatus();
      _syncCapture();
      if (!_disposed) notifyListeners();
    } catch (_) {
      _preferencesLoaded = true;
      await _refreshPermissionStatus();
      _syncCapture();
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('audio_viz_enabled', enabled);
      await prefs.setString('audio_viz_type', visualizationType);
      await prefs.setDouble('audio_viz_sensitivity', sensitivity);
      await prefs.setDouble('audio_viz_smoothing', smoothing);
      await prefs.setBool('audio_viz_waveform', showWaveform);
      await prefs.setBool('audio_viz_particles', showParticles);
      await prefs.setBool('audio_viz_mirror', mirror);
      await prefs.setBool('audio_viz_bass', reactToBass);
      await prefs.setBool('audio_viz_orb_reactive', orbAudioReactive);
      await prefs.setBool('audio_viz_smooth', smoothAnimation);
      await prefs.setDouble('audio_viz_fps', frameRate);
      BackupChangeTracker.changed();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    if (_playbackListenable != null && _playbackListener != null) {
      _playbackListenable!.removeListener(_playbackListener!);
    }
    _playbackListenable = null;
    _playbackListener = null;
    _isPlaybackActive = null;
    _captureTimer?.cancel();
    _captureTimer = null;
    super.dispose();
  }
}
