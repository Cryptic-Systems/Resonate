import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/song.dart';
import '../providers/music_provider.dart';
import 'audio_effects_bridge.dart';
import 'audio_output_route.dart';
import 'dj_analysis_service.dart';

/// Playback-owned orchestration for Psychic's per-track adaptive EQ.
///
/// This service deliberately has no BuildContext or screen lifecycle
/// dependency. It serializes track requests, coalesces rapid transitions, and
/// revalidates track/deck/route identity immediately before the native write.
class PsychicAutonomyService extends ChangeNotifier {
  PsychicAutonomyService({
    required MusicProvider music,
    required DjAnalysisService analysis,
  })  : _music = music,
        _analysis = analysis {
    _music.addListener(_onPlaybackChanged);
    unawaited(_loadPreferences());
  }

  static const _enabledKey = 'psychic_autonomous_current_track';
  static const _experimentalKey = 'psychic_experimental_abstention_override';

  final MusicProvider _music;
  final DjAnalysisService _analysis;
  bool _enabled = false;
  bool _experimentalOverride = false;
  bool _preferencesLoaded = false;
  bool _disposed = false;
  bool _applying = false;
  bool _manualRun = false;
  String? _lastRequestedSongId;
  String? _pendingSongId;
  String? _lastError;
  String? _lastAppliedSongId;

  bool get enabled => _enabled;
  bool get experimentalOverride => _experimentalOverride;
  bool get preferencesLoaded => _preferencesLoaded;
  bool get isApplying => _applying;
  String? get lastError => _lastError;
  String? get lastAppliedSongId => _lastAppliedSongId;

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    _enabled = prefs.getBool(_enabledKey) ?? false;
    _experimentalOverride = prefs.getBool(_experimentalKey) ?? false;
    _preferencesLoaded = true;
    notifyListeners();
    if (_enabled) _onPlaybackChanged();
  }

  Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, enabled);
    if (_disposed) return;
    _enabled = enabled;
    _lastRequestedSongId = null;
    _lastError = null;
    notifyListeners();
    if (enabled) {
      _onPlaybackChanged();
    } else {
      _pendingSongId = null;
      final cleared = await AudioEffectsBridge.clearLiveDspAdaptiveEqPlans();
      if (!cleared) {
        _lastError = 'Psychic could not confirm that adaptive EQ was cleared.';
        notifyListeners();
      } else {
        _lastAppliedSongId = null;
        notifyListeners();
      }
    }
  }

  Future<void> setExperimentalOverride(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_experimentalKey, enabled);
    if (_disposed) return;
    _experimentalOverride = enabled;
    notifyListeners();
    if (_enabled) _onPlaybackChanged();
  }

  void applyCurrentTrack() {
    final song = _music.currentSong;
    if (song == null || _disposed) return;
    _manualRun = true;
    _pendingSongId = song.id;
    if (!_applying) unawaited(_drainRequests());
  }

  void _onPlaybackChanged() {
    if (_disposed || !_preferencesLoaded || !_enabled) return;
    final song = _music.currentSong;
    if (song == null || song.id == _lastRequestedSongId) return;
    _lastRequestedSongId = song.id;
    _pendingSongId = song.id;
    if (!_applying) unawaited(_drainRequests());
  }

  Future<void> _drainRequests() async {
    if (_applying || _disposed) return;
    _applying = true;
    notifyListeners();
    try {
      while (!_disposed && (_enabled || _manualRun) && _pendingSongId != null) {
        final requestedId = _pendingSongId!;
        _pendingSongId = null;
        final song = _music.currentSong;
        if (song == null || song.id != requestedId) continue;
        try {
          await _analyzeAndApply(song);
          _lastError = null;
        } catch (error) {
          _lastError = error.toString().replaceFirst('Bad state: ', '');
        }
        if (_music.currentSong?.id != requestedId && (_enabled || _manualRun)) {
          final latest = _music.currentSong;
          if (latest != null) _pendingSongId = latest.id;
        }
        notifyListeners();
      }
    } finally {
      _applying = false;
      if (!_disposed) {
        notifyListeners();
        if ((_enabled || _manualRun) && _pendingSongId != null) unawaited(_drainRequests());
      }
    }
  }

  Future<void> _analyzeAndApply(Song song) async {
    // Force a fresh PCM scan so a replaced file cannot reuse a plan cached
    // under the same library song ID.
    await _analysis.analyzeSong(song, force: true);
    if (!_stillCurrent(song.id)) return;
    final report = await _analysis.getPsychicAnalysis(song.id);
    final rawPlan = report?['adaptiveEqPlan'];
    if (rawPlan is! Map ||
        (rawPlan['valid'] != true && !_experimentalOverride)) {
      throw StateError(
        'No valid Psychic adaptive-EQ plan is available for this track.',
      );
    }
    final plan = Map<String, dynamic>.from(rawPlan);
    final rawGains = plan['gainsDb'];
    if (rawGains is! List ||
        rawGains.length != 31 ||
        rawGains.any((value) => value is! num || !value.isFinite)) {
      throw StateError('The saved Psychic plan is incomplete or invalid.');
    }
    final gains = rawGains.map((value) => (value as num).toDouble()).toList();
    final confidence = (plan['confidence'] as num?)?.toDouble() ?? 0;
    final status = (plan['status'] as num?)?.toInt() ?? -1;
    final fingerprint = plan['analysisFingerprint'];
    if (fingerprint is! String || fingerprint.isEmpty) {
      throw StateError('The plan has no verified audio-content revision.');
    }

    final route = AudioOutputRouteService.instance;
    await route.start();
    final routeIdentity = route.psychicRouteIdentity;
    final deviceKind = route.psychicEffectiveDeviceKind;
    if (plan['songId'] != song.id ||
        plan['routeIdentity'] != routeIdentity ||
        plan['deviceKind'] != deviceKind) {
      throw StateError('The plan belongs to a different track or output route.');
    }
    await AudioEffectsBridge.setLiveDspOutputDeviceContext(
      routeIdentity,
      deviceKind,
    );
    final liveStatus = await AudioEffectsBridge.getLiveDspStatus();
    final deckId = liveStatus?['activeDeckId'] as String?;
    final decks = liveStatus?['liveMetersByDeck'];
    final activeDeck =
        decks is Map && deckId != null ? decks[deckId] : null;
    if (!const {'A', 'B'}.contains(deckId) ||
        activeDeck is! Map ||
        activeDeck['songId'] != song.id) {
      throw StateError('The active DSP deck is not playing the analyzed track.');
    }

    // Fence stale analysis and route changes at the last possible point.
    final latestStatus = await AudioEffectsBridge.getLiveDspStatus();
    final latestDecks = latestStatus?['liveMetersByDeck'];
    final latestDeck =
        latestDecks is Map ? latestDecks[deckId] : null;
    if (!_stillCurrent(song.id) ||
        route.psychicRouteIdentity != routeIdentity ||
        route.psychicEffectiveDeviceKind != deviceKind ||
        latestStatus?['activeDeckId'] != deckId ||
        latestDeck is! Map ||
        latestDeck['songId'] != song.id) {
      throw StateError('Playback or output changed during analysis; stale plan discarded.');
    }

    final prefs = await SharedPreferences.getInstance();
    final transitionMs =
        (prefs.getDouble('psychic_adaptive_eq_transition_ms') ?? 25.0)
            .clamp(5.0, 250.0)
            .toDouble();
    final result = await AudioEffectsBridge.setLiveDspDeckAdaptiveEqPlan(
      deckId: deckId!,
      songId: song.id,
      gainsDb: gains,
      confidence: confidence,
      status: status,
      routeIdentity: routeIdentity,
      deviceKind: deviceKind,
      transitionMs: transitionMs,
      allowExperimentalStatus: _experimentalOverride,
    );
    if (result['ok'] != true) {
      throw StateError(
        'Psychic plan was rejected: ${result['reason'] ?? 'native validation failed'}.',
      );
    }
    _lastAppliedSongId = song.id;
    _manualRun = false;
  }

  bool _stillCurrent(String songId) =>
      !_disposed && (_enabled || _manualRun) && _music.currentSong?.id == songId;

  @override
  void dispose() {
    _disposed = true;
    _music.removeListener(_onPlaybackChanged);
    super.dispose();
  }
}
