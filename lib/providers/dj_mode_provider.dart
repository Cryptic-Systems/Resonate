import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/dj_analysis_service.dart';
import '../models/song.dart';
import '../services/dj_idle_analysis_service.dart';
import '../services/dj_mode_settings_store.dart';
import '../services/dj_sfx_selection_policy.dart';
import '../dj_engine/core/dj_policy.dart';
import '../services/resonate_diagnostics.dart';
import '../services/task_notification_service.dart';
import 'music_provider.dart';

/// Optional DJ Mode layer — same obedience model as Intelligence.
///
/// When [isEnabled] is false (default), every feature gate is off and
/// [MusicProvider] playback / crossfade behavior is unchanged.
class DjModeProvider extends ChangeNotifier {
  // Automatic lifecycle scans are small resumable batches. Manual/settings
  // scans may use a larger explicit budget, but events must not launch a full
  // library decode pass in one foreground/background session.
  static const int _eventIdleScanSongBudget = 12;

  DjModeProvider({required this.music, DjAnalysisService? analysis})
      : _analysis = analysis ?? DjAnalysisService() {
    _idle = DjIdleAnalysisService(
      analysis: _analysis,
      onWaveformUpdated: _onWaveformUpdated,
      onActivityChanged: _onAnalysisActivityChanged,
    );
    _lastObservedPlaying = music.isPlaying;
    _lastObservedTransition = music.transitionInProgress;
    music.addListener(_onMusicChanged);
    ready = _load();
  }

  final MusicProvider music;
  final DjAnalysisService _analysis;
  late final DjIdleAnalysisService _idle;

  bool _enabled = false;
  bool _beatAlign = true;
  bool _tempoMatch = false;
  bool _harmonicMix = false;
  int _maxStretchPercent = 6;
  bool _analyzeIdle = true;
  bool _transitionSfx = true;
  DjAggressiveness _mixingAggressiveness = DjAggressiveness.balanced;
  DjAggressiveness _effectsAggressiveness = DjAggressiveness.balanced;
  DjSfxPersonality _sfxPersonality = DjSfxPersonality.balanced;
  double _minConfidence = 0.40;
  bool _loaded = false;
  late final Future<void> ready;
  bool _lastObservedPlaying = false;
  bool _lastObservedTransition = false;
  bool _appForeground = false;
  bool _analysisPausedForBackground = false;
  bool _analysisPausedForPlayback = false;
  int _lastAnalysisNotificationScanned = -1;
  bool _analysisNotificationActive = false;
  bool _disposed = false;
  int _waveformRevision = 0;
  int _analysisActivityRevision = 0;
  Timer? _eventScanDebounce;

  bool get isLoaded => _loaded;
  int get waveformRevision => _waveformRevision;
  int get analysisActivityRevision => _analysisActivityRevision;
  bool get isEnabled => _enabled;

  /// Effective gates: always false when master is off (like Intelligence).
  bool get beatAlignActive => _enabled && _beatAlign;
  bool get tempoMatchActive => _enabled && _tempoMatch;
  bool get harmonicMixActive => _enabled && _harmonicMix;
  bool get transitionSfx => _transitionSfx;
  DjAggressiveness get mixingAggressiveness => _mixingAggressiveness;
  DjAggressiveness get effectsAggressiveness => _effectsAggressiveness;
  DjSfxPersonality get sfxPersonality => _sfxPersonality;
  /// Compatibility alias for existing consumers; transition policy only.
  DjAggressiveness get aggressiveness => _mixingAggressiveness;
  double get minConfidence => _minConfidence;
  DjPolicy get policy => DjPolicy(
        aggressiveness: _mixingAggressiveness,
        minConfidence: _minConfidence,
        harmonicMix: harmonicMixActive,
      );
  bool get analyzeIdleActive => _analyzeIdle;
  bool get isLibraryAnalysisRunning => _idle.isAnalysisRunning;
  bool get isAnalysisPausedForBackground => _analysisPausedForBackground;
  bool get isAnalysisPausedForPlayback => _analysisPausedForPlayback;
  int get analysisScanned => _idle.scanned;
  int get analysisUpdated => _idle.updated;
  int get analysisFailed => _idle.failed;

  /// User-facing cancellation for the current bounded background analysis batch.
  void stopLibraryAnalysis() {
    _idle.stop();
    notifyListeners();
  }

  bool get beatAlign => _beatAlign;
  bool get tempoMatch => _tempoMatch;
  bool get harmonicMix => _harmonicMix;
  int get maxStretchPercent => _maxStretchPercent;
  bool get analyzeIdle => _analyzeIdle;

  DjAnalysisService get analysis => _analysis;

  /// Rehydrates DJ preferences after an imported backup changes SharedPreferences.
  Future<void> reloadFromSavedSettings() async {
    await ready;
    await _load();
  }

  Future<void> _load() async {
    try {
      _enabled = await DjModeSettingsStore.enabled();
      _beatAlign = await DjModeSettingsStore.beatAlign();
      _tempoMatch = await DjModeSettingsStore.tempoMatch();
      _harmonicMix = await DjModeSettingsStore.harmonicMix();
      _maxStretchPercent = await DjModeSettingsStore.maxStretchPercent();
      _analyzeIdle = true; // mandatory library analysis is independent of DJ playback opt-in.
      _transitionSfx = await DjModeSettingsStore.transitionSfx();
      await DjModeSettingsStore.migrateAggressivenessPreferences();
      _mixingAggressiveness = await DjModeSettingsStore.mixingAggressiveness();
      _effectsAggressiveness = await DjModeSettingsStore.effectsAggressiveness();
      _sfxPersonality = await DjModeSettingsStore.sfxPersonality();
      _minConfidence = await DjModeSettingsStore.minConfidence();
    } catch (e) {
      debugPrint('DjModeProvider load failed: $e');
    }
    _loaded = true;
    _syncToMusic();
    notifyListeners();
    _maybeStartIdleScan();
  }

  void _syncToMusic() {
    try {
      music.configureDjMode(
        beatAlignActive: beatAlignActive,
        tempoMatchActive: tempoMatchActive,
        maxStretchPercent: _maxStretchPercent,
        sfxActive: _enabled && _transitionSfx,
        analysis: _analysis,
        policy: policy,
        effectsAggressiveness: _effectsAggressiveness,
        sfxPersonality: _sfxPersonality,
      );
    } catch (e) {
      debugPrint('DjMode sync to music failed: $e');
    }
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    _syncToMusic();
    notifyListeners();
    try {
      await DjModeSettingsStore.setEnabled(value);
    } catch (e) {
      debugPrint('DjMode setEnabled failed: $e');
    }
    // Disabling DJ playback must not cancel the required library analysis queue.
    _maybeStartIdleScan();
  }

  Future<void> setBeatAlign(bool value) async {
    _beatAlign = value;
    _syncToMusic();
    notifyListeners();
    await DjModeSettingsStore.setBeatAlign(value);
  }

  Future<void> setTempoMatch(bool value) async {
    _tempoMatch = value;
    _syncToMusic();
    notifyListeners();
    await DjModeSettingsStore.setTempoMatch(value);
  }

  Future<void> setHarmonicMix(bool value) async {
    _harmonicMix = value;
    _syncToMusic();
    notifyListeners();
    await DjModeSettingsStore.setHarmonicMix(value);
  }

  Future<void> setMaxStretchPercent(int value) async {
    _maxStretchPercent = value.clamp(3, 6);
    _syncToMusic();
    notifyListeners();
    await DjModeSettingsStore.setMaxStretchPercent(_maxStretchPercent);
  }

  Future<void> setTransitionSfx(bool value) async {
    _transitionSfx = value;
    notifyListeners();
    await DjModeSettingsStore.setTransitionSfx(value);
    _syncToMusic();
  }


  Future<void> setMixingAggressiveness(DjAggressiveness value) async {
    _mixingAggressiveness = value;
    _syncToMusic();
    notifyListeners();
    await DjModeSettingsStore.setMixingAggressiveness(value);
  }

  Future<void> setEffectsAggressiveness(DjAggressiveness value) async {
    _effectsAggressiveness = value;
    _syncToMusic();
    notifyListeners();
    await DjModeSettingsStore.setEffectsAggressiveness(value);
  }

  Future<void> setSfxPersonality(DjSfxPersonality value) async {
    _sfxPersonality = value;
    _syncToMusic();
    notifyListeners();
    await DjModeSettingsStore.setSfxPersonality(value);
  }

  /// Legacy API: retain the former coupled behaviour for older callers.
  Future<void> setAggressiveness(DjAggressiveness value) async {
    await setMixingAggressiveness(value);
    await setEffectsAggressiveness(value);
  }

  Future<void> setMinConfidence(double value) async {
    _minConfidence = value.clamp(0.20, 0.80);
    _syncToMusic();
    notifyListeners();
    await DjModeSettingsStore.setMinConfidence(_minConfidence);
  }

  Future<void> setAnalyzeIdle(bool value) async {
    // Compatibility setter: the old opt-out is retired because DJ analysis
    // is now a mandatory library capability, independent of playback mode.
    _analyzeIdle = true;
    notifyListeners();
    await DjModeSettingsStore.setAnalyzeIdle(true);
    _maybeStartIdleScan();
  }

  void _onAnalysisActivityChanged() {
    if (_disposed) return;
    // Monotonic revision for completed/started analysis activity. The per-run
    // updated counter can reset and only counts newly gained BPM/key tags;
    // neither is sufficient to invalidate cached profiles after section,
    // energy, or Psychic-only improvements.
    _analysisActivityRevision++;
    if (_idle.isAnalysisRunning) {
      final scanned = _idle.scanned;
      if (_lastAnalysisNotificationScanned < 0 ||
          scanned - _lastAnalysisNotificationScanned >= 5) {
        _lastAnalysisNotificationScanned = scanned;
        _analysisNotificationActive = true;
        unawaited(TaskNotificationService.update(
          taskId: 'dj_analysis',
          title: 'Resonate DJ analysis',
          detail: scanned == 0
              ? 'Preparing the next bounded analysis batch.'
              : '${scanned} tracks checked · ${_idle.updated} improved · ${_idle.failed} failed.',
          status: 'running',
          ongoing: true,
        ));
      }
    } else if ((_analysisPausedForBackground || _analysisPausedForPlayback) &&
        _analysisNotificationActive) {
      _lastAnalysisNotificationScanned = -1;
      unawaited(TaskNotificationService.update(
        taskId: 'dj_analysis',
        title: 'Resonate DJ analysis',
        detail: _analysisPausedForBackground
            ? 'Paused while Resonate is in the background. Saved results are safe; analysis resumes when you return.'
            : 'Paused while music is playing. Analysis resumes during the next idle window.',
        status: 'paused',
        ongoing: false,
      ));
    } else if (_idle.stopRequested && _analysisNotificationActive) {
      _analysisNotificationActive = false;
      unawaited(TaskNotificationService.update(
        taskId: 'dj_analysis',
        title: 'Resonate DJ analysis',
        detail: 'Analysis batch stopped. Completed track results remain saved.',
        status: 'cancelled',
        ongoing: false,
      ));
      _lastAnalysisNotificationScanned = -1;
    } else if (_analysisNotificationActive) {
      _analysisNotificationActive = false;
      unawaited(TaskNotificationService.update(
        taskId: 'dj_analysis',
        title: 'Resonate DJ analysis',
        detail: 'Batch complete: ${_idle.scanned} tracks checked · ${_idle.updated} improved · ${_idle.failed} failed.',
        status: 'completed',
        ongoing: false,
      ));
      _lastAnalysisNotificationScanned = -1;
    }
    notifyListeners();
  }

  void _onWaveformUpdated() {
    if (_disposed) return;
    _waveformRevision++;
    notifyListeners();
  }

  /// Prioritizes analysis for a deck-loaded song immediately, including during
  /// playback. Full waveform chunk decoding remains idle-only.
  Future<void> ensureTrackWaveform(Song song) async {
    if (!_loaded || _disposed) return;
    try {
      await _idle.ensureTrackAnalysis(
        song,
        isSafeToAnalyze: _isDeckAnalysisSafe,
        isStillIdle: _isAnalysisStillIdle,
      );
      await _idle.ensureTrackWaveform(
        song,
        isStillIdle: _isAnalysisStillIdle,
      );
    } catch (error) {
      debugPrint('DJ deck analysis deferred for ${song.id}: $error');
    }
  }

  bool _isDeckAnalysisSafe() =>
      !_disposed &&
      !music.transitionInProgress &&
      _appForeground;

  void _resumePriorityAnalysis() {
    if (!_loaded || _disposed || !_isDeckAnalysisSafe()) return;
    unawaited(_idle.resumePriorityAnalysis(
      isSafeToAnalyze: _isDeckAnalysisSafe,
      isStillIdle: _isAnalysisStillIdle,
    ));
  }

  void _maybeStartIdleScan() {
    // Analysis is deliberately foreground-only; Android background work is
    // reserved for tasks with an approved, deferrable WorkManager design.
    if (!_loaded || !_appForeground || !_isAnalysisStillIdle()) return;
    // Keep automatic work to a small resumable batch. Further opportunities
    // can continue the library scan without monopolizing the process.
    unawaited(_idle.startIfNeeded(
      maxSongs: _eventIdleScanSongBudget,
      maxWaveformChunks: 2,
      isStillIdle: _isAnalysisStillIdle,
    ));
  }

  bool _isAnalysisStillIdle() =>
      _appForeground && !music.isPlaying && !music.transitionInProgress;

  /// Scans run only while the Activity is foregrounded and resume in bounded
  /// batches when the user returns to Resonate.
  /// Console visibility and route changes are not treated as foreground proof.
  void setAppForeground(bool foreground) {
    if (_appForeground == foreground) return;
    _appForeground = foreground;
    if (!foreground) {
      if (_idle.isAnalysisRunning) _analysisPausedForBackground = true;
      _analysisPausedForPlayback = false;
      _eventScanDebounce?.cancel();
      _eventScanDebounce = null;
      // Pause optional CPU-intensive analysis as soon as the app backgrounds.
      _idle.stop();
    } else {
      final wasPausedInBackground = _analysisPausedForBackground;
      _analysisPausedForBackground = false;
      _analysisPausedForPlayback = wasPausedInBackground && music.isPlaying;
      _maybeStartIdleScan();
    }
    _resumePriorityAnalysis();
    _onAnalysisActivityChanged();
  }

  /// Called by app lifecycle and audio-route events. Work is intentionally
  /// small and rate-limited so unlock/BT event bursts do not start many scans.
  void onAnalysisOpportunity(String reason) {
    if (!_loaded || !_appForeground) return;
    _eventScanDebounce?.cancel();
    _eventScanDebounce = Timer(const Duration(seconds: 8), () {
      if (!_isAnalysisStillIdle() || _idle.isRunning) {
        return;
      }

      unawaited(ResonateDiagnostics.recordDj(
        stage: 'idle_scan_trigger',
        outcome: 'scheduled',
        reason: reason,
      ));
      unawaited(_idle.startIfNeeded(
        maxSongs: _eventIdleScanSongBudget,
        maxWaveformChunks: 2,
        isStillIdle: _isAnalysisStillIdle,
      ));
    });
  }

  /// Android memory pressure is a hard stop for optional library analysis.
  /// The in-flight native decode is cooperatively cancelled and no new event
  /// batch is scheduled until a later ordinary analysis opportunity.
  void onMemoryPressure() {
    _eventScanDebounce?.cancel();
    _eventScanDebounce = null;
    _idle.stop();
  }

  void _onMusicChanged() {
    final playing = music.isPlaying;
    final transitioning = music.transitionInProgress;
    final playbackChanged = playing != _lastObservedPlaying;
    final transitionEnded = _lastObservedTransition && !transitioning;
    _lastObservedPlaying = playing;
    _lastObservedTransition = transitioning;
    if (playbackChanged) {
      if (playing) {
        if (_idle.isAnalysisRunning) _analysisPausedForPlayback = true;
        _eventScanDebounce?.cancel();
        _idle.stop();
      } else {
        _analysisPausedForPlayback = false;
        _maybeStartIdleScan();
      }
    }
    if (transitionEnded || !transitioning) _resumePriorityAnalysis();
  }

  @override
  void dispose() {
    _disposed = true;
    _eventScanDebounce?.cancel();
    music.removeListener(_onMusicChanged);
    _idle.stop();
    super.dispose();
  }

  /// Manual trigger from settings / diagnostics.
  Future<void> runIdleScanNow({int maxSongs = 1 << 30}) async {
    await _idle.startIfNeeded(
      maxSongs: maxSongs,
      maxWaveformChunks: 2,
      isStillIdle: _isAnalysisStillIdle,
    );
  }
}
