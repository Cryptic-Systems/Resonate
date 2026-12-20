import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'music_provider.dart';
import '../services/backup_change_tracker.dart';

class CrossfadeProvider extends ChangeNotifier {
  final MusicProvider music;
  double duration = 0.0;
  bool isEnabled = false;
  String fadeType = 'linear';
  bool _userChangedSettings = false;
  bool _disposed = false;
  int _loadGeneration = 0;
  int _settingsRevision = 0;
  Future<void> _saveTail = Future<void>.value();
  late final Future<void> ready;

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  CrossfadeProvider({required this.music}) {
    ready = _load();
  }

  Future<void> setDuration(double value) async {
    if (_disposed) return;
    _userChangedSettings = true;
    final revision = ++_settingsRevision;
    duration = value.clamp(0.0, 12000.0).toDouble();
    isEnabled = duration > 0;
    await _syncPlayerSettings();
    await _save(revision);
    _notifyIfAlive();
  }

  Future<void> toggleCrossfade(bool value) async {
    if (_disposed) return;
    _userChangedSettings = true;
    final revision = ++_settingsRevision;
    isEnabled = value;
    if (!isEnabled) {
      duration = 0.0;
    } else if (duration == 0.0) {
      duration = 3000.0;
    }
    await _syncPlayerSettings();
    await _save(revision);
    _notifyIfAlive();
  }

  Future<void> _syncPlayerSettings() async {
    await music.setCrossfadeEnabled(isEnabled);
    if (duration > 0) {
      await music.setCrossfadeDuration(duration.round());
    }
    await music.setCrossfadeFadeType(fadeType);
  }

  Future<void> setFadeType(String value) async {
    if (_disposed) return;
    const validTypes = ['linear', 'equal_power', 'ease_in', 'ease_out', 'ease_in_out'];
    if (!validTypes.contains(value)) return;
    _userChangedSettings = true;
    final revision = ++_settingsRevision;
    fadeType = value;
    await music.setCrossfadeFadeType(value);
    await _save(revision);
    _notifyIfAlive();
  }

  Future<void> reset() async {
    if (_disposed) return;
    _userChangedSettings = true;
    final revision = ++_settingsRevision;
    duration = 0.0;
    isEnabled = false;
    fadeType = 'linear';
    await _syncPlayerSettings();
    await _save(revision);
    _notifyIfAlive();
  }

  String getDurationString() {
    if (duration <= 0) return 'Off';
    if (duration < 1000) return '${duration.round()}ms';
    final seconds = duration / 1000;
    return seconds == seconds.roundToDouble()
        ? '${seconds.toInt()}s'
        : '${seconds.toStringAsFixed(1)}s';
  }

  Future<void> applyPreset(double value) => setDuration(value);

  /// Re-read crossfade preferences after restoring a portable settings bundle.
  Future<void> reloadFromSavedSettings() async {
    if (_disposed) return;
    _userChangedSettings = false;
    await _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final prefs = await SharedPreferences.getInstance();
      // A quick user interaction must win over a slow initial preferences read.
      if (_disposed || generation != _loadGeneration || _userChangedSettings) return;
      isEnabled = prefs.getBool('crossfade_enabled') ?? false;
      duration = prefs.getDouble('crossfade_duration') ?? 0.0;
      fadeType = prefs.getString('crossfade_fade_type') ?? 'linear';
      if (!['linear', 'equal_power', 'ease_in', 'ease_out', 'ease_in_out'].contains(fadeType)) {
        fadeType = 'linear';
      }
      await _syncPlayerSettings();
      if (_disposed || generation != _loadGeneration) return;
      // Restored settings can arrive after playback has already started. Ask
      // the canonical player to evaluate its current position immediately;
      // do not wait for the next user toggle or track-state event.
      music.onCrossfadeSettingsRestored();
      _notifyIfAlive();
    } catch (e) {
      debugPrint('Crossfade settings load failed: $e');
    }
  }

  Future<void> _save(int revision) {
    // Serialize preference writes and discard stale settings operations. Rapid
    // slider/toggle changes must never let an older async write win last.
    final enabled = isEnabled;
    final savedDuration = duration;
    final savedFadeType = fadeType;
    final operation = _saveTail.then((_) async {
      if (_disposed || revision != _settingsRevision) return;
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_disposed || revision != _settingsRevision) return;
        await prefs.setBool('crossfade_enabled', enabled);
        await prefs.setDouble('crossfade_duration', savedDuration);
        await prefs.setString('crossfade_fade_type', savedFadeType);
        BackupChangeTracker.changed();
      } catch (e) {
        debugPrint('Crossfade settings save failed: $e');
      }
    });
    _saveTail = operation;
    return operation;
  }

  @override
  void dispose() {
    _disposed = true;
    _loadGeneration++;
    super.dispose();
  }
}
