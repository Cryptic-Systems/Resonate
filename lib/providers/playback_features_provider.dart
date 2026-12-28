import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'music_provider.dart';
import '../services/loudness_service.dart';
import '../services/workspace_lifecycle_coordinator.dart';

class PlaybackFeaturesProvider extends ChangeNotifier implements WorkspaceLifecycleParticipant {
  final MusicProvider music;
  final WorkspaceLifecycleCoordinator? _workspaceLifecycle;
  bool _workspaceActive = true;
  double speed = 1.0;
  double pitch = 1.0;
  bool normalizationEnabled = false;
  double targetLoudness = -14.0;
  int sleepRemainingSeconds = 0;
  String? normalizedSongId;
  double? _normalizedTargetLoudness;
  double _normalizationGainDb = 0.0;

  double get _normalizationTrackLevel => normalizationEnabled
      ? math.pow(10.0, _normalizationGainDb / 20.0).toDouble().clamp(0.0, 1.0).toDouble()
      : 1.0;
  Timer? _sleepTimer;
  String? _lastSongId;
  String? _lastEngine;
  int _sleepGeneration = 0;
  DateTime? _sleepDeadline;
  bool _sleepTickInFlight = false;
  // Serialize native sleep-fade mutations so a stale tick cannot reapply a
  // fade after cancellation or replacement has already cleared it.
  Future<void> _sleepFadeOperations = Future<void>.value();
  bool _disposed = false;
  int _normalizationGeneration = 0;
  // Coalesce high-frequency pitch slider updates. Media3's Sonic processor
  // must not be repeatedly rebuilt for every pointer event, which can cause
  // audible buffering during a drag. The latest value is still applied while
  // the user moves the control and flushed on release.
  Timer? _pitchApplyTimer;
  Future<void> _pitchApplyTail = Future<void>.value();
  final LoudnessService _loudnessService = LoudnessService();
  late final Future<void> ready;

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _enqueueSleepFade(int generation, {double? scale}) {
    final operation = _sleepFadeOperations.then((_) async {
      if (generation != _sleepGeneration) return;
      if (scale == null) {
        await music.clearSleepFade();
      } else {
        await music.setSleepFadeScale(scale);
      }
    });
    _sleepFadeOperations = operation.catchError((Object error) {
      debugPrint('Sleep fade update failed: $error');
    });
    return _sleepFadeOperations;
  }

  PlaybackFeaturesProvider({
    required this.music,
    WorkspaceLifecycleCoordinator? workspaceLifecycle,
  }) : _workspaceLifecycle = workspaceLifecycle {
    music.addListener(_syncEngineIfNeeded);
    _workspaceLifecycle?.register(this);
    ready = _load();
  }

  bool get sleepTimerActive => sleepRemainingSeconds > 0;

  void _syncEngineIfNeeded() {
    if (_disposed || !_workspaceActive) return;
    final songId = music.currentSong?.id;
    final engine = music.activeEngineLabel;
    if (songId == _lastSongId && engine == _lastEngine) return;
    final trackChanged = songId != _lastSongId;
    _lastSongId = songId;
    _lastEngine = engine;
    if (trackChanged) {
      unawaited(_refreshNormalizationForCurrentSong());
    } else {
      unawaited(applyToActiveEngine());
    }
  }

  Future<void> setSpeed(double value) async {
    // Keep the user-facing rate range stable; MusicProvider applies it
    // only through the canonical Media3 session when one is available.
    speed = value.clamp(0.5, 2.0).toDouble();
    try {
      if (_workspaceActive) await music.setPlaybackSpeedForFeatures(speed);
    } catch (e) {
      debugPrint('Playback speed failed: $e');
    }
    await _save();
    _notifyIfAlive();
  }

  Future<void> setPitch(double value) async {
    pitch = value.clamp(0.5, 2.0).toDouble();
    _pitchApplyTimer?.cancel();
    _pitchApplyTimer = Timer(const Duration(milliseconds: 45), () {
      _enqueuePitchApply(pitch);
    });
    _notifyIfAlive();
  }

  /// Flush the final slider value and persist it once after the drag ends.
  Future<void> finishPitchChange() async {
    _pitchApplyTimer?.cancel();
    _pitchApplyTimer = null;
    _enqueuePitchApply(pitch);
    await _pitchApplyTail;
    await _save();
    _notifyIfAlive();
  }

  void _enqueuePitchApply(double target) {
    _pitchApplyTail = _pitchApplyTail.then((_) async {
      if (!_disposed && _workspaceActive) {
        await music.setPlaybackPitchForFeatures(target);
      }
    }).catchError((Object error) {
      debugPrint('Playback pitch failed: $error');
    });
  }

  Future<void> setNormalizationEnabled(bool value) async {
    normalizationEnabled = value;
    if (value) {
      if (_workspaceActive) {
        unawaited(_refreshNormalizationForCurrentSong());
      }
    } else {
      ++_normalizationGeneration;
      normalizedSongId = null;
      _normalizedTargetLoudness = null;
      _normalizationGainDb = 0.0;
      await _applyNormalization();
    }
    await _save();
    notifyListeners();
  }

  Future<void> setTargetLoudness(double value) async {
    targetLoudness = value.clamp(-20.0, -8.0).toDouble();
    if (normalizationEnabled && _workspaceActive) {
      unawaited(_refreshNormalizationForCurrentSong(force: true));
    }
    await _save();
    notifyListeners();
  }

  Future<void> applyTrackGain(String songId, double gainDb) async {
    if (!_workspaceActive) return;
    ++_normalizationGeneration;
    normalizedSongId = songId;
    _normalizationGainDb = gainDb.isFinite ? gainDb : 0.0;
    if (!normalizationEnabled) return;
    _normalizedTargetLoudness = targetLoudness;
    await _applyNormalization();
    notifyListeners();
  }

  Future<void> _refreshNormalizationForCurrentSong({bool force = false}) async {
    if (!_workspaceActive) return;
    final generation = ++_normalizationGeneration;
    final song = music.currentSong;
    if (!normalizationEnabled || song == null) {
      normalizedSongId = null;
      _normalizedTargetLoudness = null;
      _normalizationGainDb = 0.0;
      await _applyNormalization();
      return;
    }
    bool cancelled() => _disposed ||
        !_workspaceActive ||
        generation != _normalizationGeneration ||
        !normalizationEnabled ||
        music.currentSong?.id != song.id;
    // Never carry the previous track's trim into a newly selected track while
    // its own cache is being resolved or its analysis is running.
    normalizedSongId = null;
    _normalizedTargetLoudness = null;
    _normalizationGainDb = 0.0;
    await _applyNormalization();
    if (cancelled()) return;
    try {
      var result = force ? null : await _loudnessService.getCached(song);
      if (cancelled()) return;
      if (result == null ||
          (result.targetRmsDbfs - targetLoudness).abs() >= 0.001) {
        result = await _loudnessService.scanSong(
          song,
          targetRmsDbfs: targetLoudness,
          force: force,
          isCancelled: cancelled,
        );
      }
      if (cancelled() || result == null) return;
      normalizedSongId = song.id;
      _normalizedTargetLoudness = targetLoudness;
      _normalizationGainDb = result.gainDb;
      await _applyNormalization();
      if (!cancelled()) _notifyIfAlive();
    } catch (error) {
      if (!cancelled()) {
        debugPrint('Track loudness normalization failed: $error');
      }
    }
  }

  Future<void> _applyNormalization() async {
    if (!_workspaceActive) return;
    try {
      // MusicProvider selects the canonical backend. On Media3, normalization
      // is composed as attenuation-only track gain with the other gain factors.
      await music.setNormalizationForFeatures(
        targetGainMillibels: _normalizationGainDb * 100.0,
        enabled: normalizationEnabled,
        trackLevel: _normalizationTrackLevel,
      );
    } catch (e) {
      debugPrint('Volume normalization failed: $e');
    }
  }

  Future<void> applyToActiveEngine() async {
    if (_disposed || !_workspaceActive) return;
    try {
      await music.setPlaybackSpeedForFeatures(speed.clamp(0.5, 2.0).toDouble());
      await music.setPlaybackPitchForFeatures(pitch.clamp(0.5, 2.0).toDouble());
      await music.setNormalizationForFeatures(
        targetGainMillibels: _normalizationGainDb * 100.0,
        enabled: normalizationEnabled,
        trackLevel: _normalizationTrackLevel,
      );
    } catch (e) {
      debugPrint('Active playback feature sync failed: $e');
    }
  }

  @override
  Future<void> onWorkspaceChanged(ResonateWorkspace workspace) async {
    final active = workspace == ResonateWorkspace.player;
    if (_workspaceActive == active) return;
    _workspaceActive = active;
    if (!active) {
      // Keep the shared sleep timer alive, but cancel Player-only loudness
      // analysis and stop applying Player rate/normalization controls to DJ decks.
      ++_normalizationGeneration;
      return;
    }
    _lastSongId = music.currentSong?.id;
    _lastEngine = music.activeEngineLabel;
    await music.setPlaybackSpeedForFeatures(speed.clamp(0.5, 2.0).toDouble());
    await music.setPlaybackPitchForFeatures(pitch.clamp(0.5, 2.0).toDouble());
    final currentSongId = music.currentSong?.id;
    final normalizationIsStale = normalizationEnabled &&
        (normalizedSongId != currentSongId ||
            _normalizedTargetLoudness != targetLoudness);
    if (normalizationIsStale) {
      await _refreshNormalizationForCurrentSong();
    } else {
      await _applyNormalization();
    }
  }

  static const int _fadeOutSeconds = 45;

  Future<void> startSleepTimer(Duration duration) async {
    if (_disposed) return;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    final gen = ++_sleepGeneration;
    sleepRemainingSeconds = duration.inSeconds.clamp(1, 24 * 60 * 60);
    _sleepDeadline = DateTime.now().add(Duration(seconds: sleepRemainingSeconds));
    // Clear the previous fade before arming this timer. A newer start or
    // cancellation invalidates this queued operation by generation.
    await _enqueueSleepFade(gen);
    if (_disposed || gen != _sleepGeneration) return;
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (gen != _sleepGeneration) {
        timer.cancel();
        return;
      }
      unawaited(_onSleepTick(timer, gen));
    });
    notifyListeners();
  }

  Future<void> _onSleepTick(Timer timer, int gen) async {
    if (gen != _sleepGeneration || _sleepTickInFlight) return;
    _sleepTickInFlight = true;
    try {
      final deadline = _sleepDeadline;
      if (deadline != null) {
        sleepRemainingSeconds = deadline.difference(DateTime.now()).inSeconds.clamp(0, 24 * 60 * 60);
      }
      if (sleepRemainingSeconds <= 0) {
        timer.cancel();
        sleepRemainingSeconds = 0;
        // Revalidate immediately before issuing the transport command. A timer
        // cancelled/replaced while a prior tick was awaiting must not pause audio.
        if (gen != _sleepGeneration) return;
        try {
          // Must go through MusicProvider so _userWantsPlaying is cleared.
          await music.pause(source: 'sleep_timer');
        } catch (e) {
          debugPrint('Sleep timer pause failed: $e');
        }
        await _enqueueSleepFade(gen);
        if (gen == _sleepGeneration) {
          _sleepDeadline = null;
          _notifyIfAlive();
        }
        return;
      }

      sleepRemainingSeconds =
          sleepRemainingSeconds.clamp(0, 24 * 60 * 60);
      if (sleepRemainingSeconds <= _fadeOutSeconds &&
          gen == _sleepGeneration) {
        final t =
            (sleepRemainingSeconds / _fadeOutSeconds).clamp(0.0, 1.0);
        await _enqueueSleepFade(gen, scale: t);
      }
      if (gen == _sleepGeneration) _notifyIfAlive();
    } finally {
      _sleepTickInFlight = false;
    }
  }

  void cancelSleepTimer() {
    if (_disposed) return;
    _sleepGeneration++;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepRemainingSeconds = 0;
    _sleepDeadline = null;
    unawaited(_enqueueSleepFade(_sleepGeneration));
    notifyListeners();
  }

  String get sleepTimerLabel {
    if (sleepRemainingSeconds <= 0) return 'Off';
    final hours = sleepRemainingSeconds ~/ 3600;
    final minutes = (sleepRemainingSeconds % 3600) ~/ 60;
    final seconds = sleepRemainingSeconds % 60;
    if (hours > 0) return '${hours}h ${minutes}m';
    if (minutes > 0) return '${minutes}m ${seconds}s';
    return '${seconds}s';
  }

  /// Reapply restored speed, pitch and normalization preferences to playback.
  Future<void> reloadFromSavedSettings() => _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed) return;
      speed = prefs.getDouble('playback_speed') ?? 1.0;
      pitch = prefs.getDouble('playback_pitch') ?? 1.0;
      normalizationEnabled = prefs.getBool('normalization_enabled') ?? false;
      targetLoudness = prefs.getDouble('target_loudness') ?? -14.0;
      await applyToActiveEngine();
      if (_disposed) return;
      _lastSongId = music.currentSong?.id;
      _lastEngine = music.activeEngineLabel;
      if (normalizationEnabled && music.currentSong != null) {
        unawaited(_refreshNormalizationForCurrentSong());
      }
    } catch (e) {
      debugPrint('Playback settings load failed: $e');
    }
    _notifyIfAlive();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('playback_speed', speed);
      await prefs.setDouble('playback_pitch', pitch);
      await prefs.setBool('normalization_enabled', normalizationEnabled);
      await prefs.setDouble('target_loudness', targetLoudness);
    } catch (e) {
      debugPrint('Playback settings save failed: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pitchApplyTimer?.cancel();
    _pitchApplyTimer = null;
    _workspaceLifecycle?.unregister(this);
    ++_normalizationGeneration;
    music.removeListener(_syncEngineIfNeeded);
    // Invalidate any asynchronous tick already in flight. Without advancing
    // the generation, a tick awaiting a fade update could still pause playback
    // after this provider has been torn down.
    _sleepGeneration++;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepDeadline = null;
    sleepRemainingSeconds = 0;
    // Provider disposal must not leave a native/Media3 gain fade applied.
    unawaited(_enqueueSleepFade(_sleepGeneration));
    super.dispose();
  }
}
