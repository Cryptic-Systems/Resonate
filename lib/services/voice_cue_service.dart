import 'dart:async';
import 'dart:convert';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'voice_cue_router.dart';
import 'voice_cue_event_matcher.dart';
import 'workspace_lifecycle_coordinator.dart';

/// Manifest-backed short voice feedback. Original recordings and dynamics are
/// preserved; this service does not normalize or transcode audio.
class _QueuedVoiceCue {
  _QueuedVoiceCue({
    required this.cueId, required this.origin, required this.eventId,
    required this.confirmed, required this.allowedOrigins, required this.priority,
    required this.expiresAt, required this.semanticGroupOverride, required this.sequence,
  });
  final String cueId;
  final VoiceCueOrigin origin;
  final String eventId;
  final bool confirmed;
  final List<VoiceCueOrigin>? allowedOrigins;
  final int priority;
  final DateTime expiresAt;
  final String? semanticGroupOverride;
  final int sequence;
  final Completer<bool> result = Completer<bool>();
}

class VoiceCueService implements WorkspaceLifecycleParticipant {
  VoiceCueService._();

  static final VoiceCueService instance = VoiceCueService._();
  static const String _manifestAsset =
      'assets/audio/resonate_voice/voice_manifest.json';
  static const String _enabledKey = 'resonate_voice_feedback_enabled';
  static const String _assetRoot = 'assets/audio/resonate_voice/';

  AudioPlayer? _player;
  AudioPlayer get _audioPlayer => _player ??= AudioPlayer(
        // Voice cues must mix over Media3 without requesting audio focus or
        // subscribing to interruption handling that can pause the main track.
        handleAudioSessionActivation: false,
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );

  Future<void> _configureVoicePlayer(AudioPlayer player) {
    final existing = _playerConfiguration;
    if (existing != null) return existing;
    final configuration = () async {
      // Android's shared audio_session configuration is owned by the music
      // transport. Give the independent cue player explicit speech attributes on the
      // media output route, without claiming focus or changing Media3's attributes.
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        await player.setAndroidAudioAttributes(
          const AndroidAudioAttributes(
            contentType: AndroidAudioContentType.speech,
            flags: AndroidAudioFlags.none,
            usage: AndroidAudioUsage.media,
          ),
        );
      }
      await player.setVolume(1.0);
    }();
    _playerConfiguration = configuration;
    return configuration.catchError((Object error) {
      _playerConfiguration = null;
      throw error;
    });
  }

  void _logBlocked(String cueId, String reason) {
    debugPrint('Resonate voice cue blocked (' + cueId + '): ' + reason);
  }
  final VoiceCueRouter _router = VoiceCueRouter();
  final VoiceCueEventMatcher _eventMatcher = const VoiceCueEventMatcher();
  final List<_QueuedVoiceCue> _queue = <_QueuedVoiceCue>[];
  final Map<String, DateTime> _lastCueSpokenAt = <String, DateTime>{};
  final Map<String, DateTime> _lastGroupSpokenAt = <String, DateTime>{};
  static const int _maxQueuedCues = 24;
  int _queueSequence = 0;
  bool _drainingQueue = false;
  int _activePriority = 0;
  int _cueGeneration = 0;
  Completer<void>? _activePlaybackFinished;
  Map<String, Map<String, dynamic>>? _manifest;
  bool _speaking = false;
  bool _requestInFlight = false;
  bool _settingsChangeInFlight = false;
  bool? _enabledOverride;
  int _generation = 0;
  int _workspaceGeneration = 0;
  ResonateWorkspace _activeWorkspace = ResonateWorkspace.player;
  WorkspaceLifecycleCoordinator? _workspaceLifecycle;
  VoiceCueOrigin? _speakingOrigin;
  Future<void>? _loading;
  Future<void>? _playerConfiguration;
  Future<void> Function(bool active)? _musicDucking;

  void attachMusicDucking(Future<void> Function(bool active) callback) {
    _musicDucking = callback;
  }

  Future<void> _setMusicDucked(bool active) async {
    try {
      await _musicDucking?.call(active);
    } catch (error) {
      debugPrint('Resonate voice cue music duck update failed: $error');
    }
  }

  bool get isSpeaking => _speaking;

  void attachWorkspaceLifecycle(WorkspaceLifecycleCoordinator coordinator) {
    if (identical(_workspaceLifecycle, coordinator)) return;
    _workspaceLifecycle?.unregister(this);
    _workspaceLifecycle = coordinator;
    _activeWorkspace = coordinator.activeWorkspace;
    coordinator.register(this);
  }

  bool _originAllowedInWorkspace(VoiceCueOrigin origin) =>
      voiceCueOriginAllowedInWorkspace(origin, _activeWorkspace);

  bool _hasFlutterServicesBinding() {
    try {
      ServicesBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> onWorkspaceChanged(ResonateWorkspace workspace) async {
    if (_activeWorkspace == workspace) return;
    _activeWorkspace = workspace;
    _workspaceGeneration++;
    final speakingOrigin = _speakingOrigin;
    if (speakingOrigin != null && !_originAllowedInWorkspace(speakingOrigin)) {
      final player = _player;
      if (player != null) {
        try {
          await player.stop();
        } catch (_) {}
      }
      _speaking = false;
      _speakingOrigin = null;
      _activePriority = 0;
      final finished = _activePlaybackFinished;
      if (finished != null && !finished.isCompleted) finished.complete();
      _activePlaybackFinished = null;
      await _setMusicDucked(false);
    }
    _cancelQueuedCues(invalidWorkspaceOnly: true);
  }

  void _cancelQueuedCues({bool invalidWorkspaceOnly = false}) {
    final pending = _queue.toList();
    _queue.clear();
    for (final request in pending) {
      if (invalidWorkspaceOnly && _originAllowedInWorkspace(request.origin)) {
        _queue.add(request);
      } else if (!request.result.isCompleted) {
        request.result.complete(false);
      }
    }
  }

  Future<void> setEnabled(bool enabled) async {
    // Invalidate pending source loads on every preference change and block
    // new requests until persistence/stop work is settled.
    final generation = ++_generation;
    _enabledOverride = enabled;
    _settingsChangeInFlight = true;
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool(_enabledKey, enabled);
      if (generation != _generation) return;
      if (!enabled) {
        _cancelQueuedCues();
        try {
          await _player?.stop();
        } catch (_) {}
        _speaking = false;
        _speakingOrigin = null;
        _activePriority = 0;
        final finished = _activePlaybackFinished;
        if (finished != null && !finished.isCompleted) finished.complete();
        _activePlaybackFinished = null;
        await _setMusicDucked(false);
        _router.resetSession();
      }
    } finally {
      if (generation == _generation) _settingsChangeInFlight = false;
    }
  }

  Future<bool> isEnabled() async {
    final override = _enabledOverride;
    if (override != null) return override;
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_enabledKey) ?? true;
  }

  Future<void> _ensureManifest() async {
    if (_manifest != null) return;
    final pending = _loading;
    if (pending != null) {
      await pending;
      return;
    }
    final completer = Completer<void>();
    _loading = completer.future;
    try {
      final raw = await rootBundle.loadString(_manifestAsset);
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['assets'] is! List) {
        throw const FormatException('Invalid Resonate voice manifest structure');
      }
      final indexed = <String, Map<String, dynamic>>{};
      for (final value in decoded['assets'] as List<dynamic>) {
        if (value is! Map<String, dynamic>) continue;
        final id = value['id'];
        if (id is String && id.trim().isNotEmpty && !indexed.containsKey(id)) {
          indexed[id] = value;
        }
      }
      _manifest = indexed;
      completer.complete();
    } catch (_) {
      // The initiating request receives the original error and handles it.
      // Complete the shared waiter normally so an unobserved pending future
      // cannot surface as an uncaught async error in tests or early startup.
      if (!completer.isCompleted) completer.complete();
      rethrow;
    } finally {
      _loading = null;
    }
  }

  Future<bool> speak({
    required String cueId,
    required VoiceCueOrigin origin,
    required String eventId,
    bool confirmed = true,
    List<VoiceCueOrigin>? allowedOrigins,
    int? priority,
    DateTime? expiresAt,
    String? semanticGroupOverride,
  }) async {
    if (!_hasFlutterServicesBinding()) {
      _logBlocked(cueId, 'Flutter services binding is not ready');
      return false;
    }
    if (_settingsChangeInFlight || !_originAllowedInWorkspace(origin)) {
      _logBlocked(cueId, 'preference update or workspace gate rejected cue');
      return false;
    }
    try {
      await _ensureManifest();
    } catch (error) {
      _logBlocked(cueId, 'manifest unavailable: $error');
      return false;
    }
    final entry = _manifest?[cueId];
    final manifestPriority = entry?['queuePriority'] is int
        ? entry!['queuePriority'] as int
        : 30;
    final request = _QueuedVoiceCue(
      cueId: cueId, origin: origin, eventId: eventId, confirmed: confirmed,
      allowedOrigins: allowedOrigins, priority: priority ?? manifestPriority,
      expiresAt: expiresAt ?? DateTime.now().add(const Duration(seconds: 20)),
      semanticGroupOverride: semanticGroupOverride, sequence: _queueSequence++,
    );
    _enqueue(request);
    return request.result.future;
  }

  Future<bool> speakForEvent({
    required String eventType,
    required VoiceCueOrigin origin,
    required String eventId,
    required String semanticGroup,
    required String fallbackCueId,
    bool confirmed = true,
    List<VoiceCueOrigin>? allowedOrigins,
    int? priority,
    DateTime? expiresAt,
  }) async {
    try {
      await _ensureManifest();
    } catch (error) {
      _logBlocked(fallbackCueId, 'event manifest unavailable: $error');
      return false;
    }
    final match = _eventMatcher.select(
      entries: _manifest!.values,
      eventType: eventType,
      origin: origin.name,
    );
    final cueId = match?['id'] is String ? match!['id'] as String : fallbackCueId;
    final manifestPriority = match?['queuePriority'] is int ? match!['queuePriority'] as int : 30;
    return speak(
      cueId: cueId, origin: origin, eventId: eventId, confirmed: confirmed,
      allowedOrigins: allowedOrigins, priority: priority ?? manifestPriority,
      expiresAt: expiresAt, semanticGroupOverride: semanticGroup,
    );
  }

  void _enqueue(_QueuedVoiceCue request) {
    if (_queue.length >= _maxQueuedCues) {
      _queue.sort((a, b) {
        final order = a.priority.compareTo(b.priority);
        return order != 0 ? order : b.sequence.compareTo(a.sequence);
      });
      final lowest = _queue.first;
      if (request.priority <= lowest.priority) {
        request.result.complete(false);
        _logBlocked(request.cueId, 'voice cue queue is full');
        return;
      }
      _queue.removeAt(0);
      if (!lowest.result.isCompleted) lowest.result.complete(false);
    }
    _queue.add(request);
    if (request.priority >= 90 &&
        (_speaking || _requestInFlight) &&
        _activePriority < request.priority) {
      // Invalidate preparation as well as stop audible playback. Without this
      // token, a cue interrupted while loading its asset could start afterward.
      _cueGeneration++;
      unawaited(_player?.stop() ?? Future<void>.value());
    }
    unawaited(_drainQueue());
  }

  Future<void> _drainQueue() async {
    if (_drainingQueue) return;
    _drainingQueue = true;
    try {
      while (_queue.isNotEmpty) {
        _queue.sort((a, b) {
          final order = b.priority.compareTo(a.priority);
          return order != 0 ? order : a.sequence.compareTo(b.sequence);
        });
        final request = _queue.removeAt(0);
        if (!DateTime.now().isBefore(request.expiresAt) ||
            !_originAllowedInWorkspace(request.origin) || _settingsChangeInFlight) {
          if (!request.result.isCompleted) request.result.complete(false);
          continue;
        }
        final started = await _speakNow(
          cueId: request.cueId, origin: request.origin, eventId: request.eventId,
          confirmed: request.confirmed, allowedOrigins: request.allowedOrigins,
          semanticGroupOverride: request.semanticGroupOverride, priority: request.priority,
          expiresAt: request.expiresAt,
        );
        if (!request.result.isCompleted) request.result.complete(started);
        if (started) {
          final finished = _activePlaybackFinished;
          if (finished != null) {
            try { await finished.future.timeout(const Duration(seconds: 22)); } catch (_) {}
          }
        }
      }
    } finally {
      _drainingQueue = false;
      if (_queue.isNotEmpty) unawaited(_drainQueue());
    }
  }

  Future<bool> _speakNow({
    required String cueId,
    required VoiceCueOrigin origin,
    required String eventId,
    bool confirmed = true,
    List<VoiceCueOrigin>? allowedOrigins,
    String? semanticGroupOverride,
    int priority = 30,
    required DateTime expiresAt,
  }) async {
    if (!_hasFlutterServicesBinding()) {
      _logBlocked(cueId, 'Flutter services binding is not ready');
      return false;
    }
    if (_settingsChangeInFlight) {
      _logBlocked(cueId, 'voice preference update is in progress');
      return false;
    }
    if (_requestInFlight) {
      _logBlocked(cueId, 'another cue is loading');
      return false;
    }
    if (_speaking) {
      _logBlocked(cueId, 'another cue is already playing');
      return false;
    }
    if (!_originAllowedInWorkspace(origin)) {
      _logBlocked(cueId, 'origin is not allowed in the active workspace');
      return false;
    }
    _requestInFlight = true;
    _activePriority = priority;
    final cueGeneration = _cueGeneration;
    final generation = _generation;
    final workspaceGeneration = _workspaceGeneration;
    String? reservedGroup;
    try {
      if (!await isEnabled() || generation != _generation ||
          cueGeneration != _cueGeneration ||
          workspaceGeneration != _workspaceGeneration ||
          !_originAllowedInWorkspace(origin)) {
        _logBlocked(cueId, 'disabled or request became stale before manifest load');
        return false;
      }
      await _ensureManifest();
      if (generation != _generation ||
          cueGeneration != _cueGeneration ||
          workspaceGeneration != _workspaceGeneration ||
          !_originAllowedInWorkspace(origin) ||
          _settingsChangeInFlight ||
          !await isEnabled()) {
        _logBlocked(cueId, 'disabled or request became stale after manifest load');
        return false;
      }

      final entry = _manifest?[cueId];
      if (entry == null) {
        _logBlocked(cueId, 'cue ID is missing from the manifest');
        return false;
      }
      if (entry['runtimeEnabled'] != true) {
        _logBlocked(cueId, 'cue is not runtime-enabled');
        return false;
      }
      final assetPath = entry['assetPath'];
      final category = entry['category'];
      final filename = entry['filename'];
      if (assetPath is! String ||
          category is! String ||
          filename is! String ||
          !assetPath.startsWith(_assetRoot) ||
          category.codeUnits.contains(92) ||
          filename.contains('/') ||
          filename.codeUnits.contains(92) ||
          assetPath.split('/').contains('..') ||
          assetPath.contains('\\') ||
          !assetPath.endsWith('.mp3') ||
          assetPath != '$_assetRoot$category/$filename') {
        debugPrint('Resonate voice cue has an unsafe asset path ($cueId)');
        return false;
      }

      final route = _parseRoute(entry['routingProposal']);
      if (route == null) {
        _logBlocked(cueId, 'manifest route is invalid');
        return false;
      }
      final groupValue = entry['semanticGroupProposal'];
      if (groupValue is! String || groupValue.trim().isEmpty) {
        _logBlocked(cueId, 'manifest semantic group is invalid');
        return false;
      }
      final group = semanticGroupOverride?.trim().isNotEmpty == true ? semanticGroupOverride!.trim() : groupValue;
      final manifestOrigins = (entry['allowedOrigins'] as List<dynamic>?)
              ?.map(_parseOrigin)
              .whereType<VoiceCueOrigin>()
              .toSet() ??
          <VoiceCueOrigin>{};
      final origins = allowedOrigins == null
          ? manifestOrigins.toList()
          : manifestOrigins.intersection(allowedOrigins.toSet()).toList();
      if (route == VoiceCueRoute.conditional && origins.isEmpty) {
        _logBlocked(cueId, 'manifest and call-site origin permissions do not intersect');
        return false;
      }

      final now = DateTime.now();
      final cueCooldownMs = entry['repeatCooldownMs'] is int ? (entry['repeatCooldownMs'] as int).clamp(0, 300000) : 12000;
      final groupCooldownMs = group == 'transition_feedback' ? 30000 : group == 'risk_feedback' ? 2500 : 8000;
      final lastCueAt = _lastCueSpokenAt[cueId];
      final groupKey = '${origin.name}:$group';
      final lastGroupAt = _lastGroupSpokenAt[groupKey];
      if (lastCueAt != null && now.difference(lastCueAt).inMilliseconds < cueCooldownMs) {
        _logBlocked(cueId, 'same cue is inside its repeat cooldown');
        return false;
      }
      if (lastGroupAt != null && now.difference(lastGroupAt).inMilliseconds < groupCooldownMs) {
        _logBlocked(cueId, 'semantic group is inside its repeat cooldown');
        return false;
      }

      final decision = _router.evaluate(VoiceCueRequest(
        cueId: cueId,
        route: route,
        origin: origin,
        eventId: eventId,
        semanticGroup: group,
        voiceFeedbackEnabled: true,
        confirmed: confirmed,
        expiresAt: expiresAt,
        allowedOrigins: origins,
      ));
      if (!decision.allowed) {
        _logBlocked(cueId, 'router rejected cue: ' + decision.reason.toString());
        return false;
      }
      reservedGroup = group;

      final player = _audioPlayer;
      await _configureVoicePlayer(player);
      await player.setAudioSource(AudioSource.asset(assetPath));
      if (generation != _generation ||
          cueGeneration != _cueGeneration ||
          workspaceGeneration != _workspaceGeneration ||
          !_originAllowedInWorkspace(origin) ||
          _settingsChangeInFlight ||
          !DateTime.now().isBefore(expiresAt) ||
          !await isEnabled()) {
        _router.release(eventId: eventId, semanticGroup: group);
        reservedGroup = null;
        try {
          await player.stop();
        } catch (_) {}
        _logBlocked(cueId, 'request became stale before native playback started');
        return false;
      }

      _speaking = true;
      _speakingOrigin = origin;
      _activePriority = priority;
      await _setMusicDucked(true);
      if (generation != _generation ||
          cueGeneration != _cueGeneration ||
          workspaceGeneration != _workspaceGeneration ||
          !_originAllowedInWorkspace(origin) ||
          _settingsChangeInFlight ||
          !DateTime.now().isBefore(expiresAt) ||
          !await isEnabled()) {
        _speaking = false;
        _speakingOrigin = null;
        await _setMusicDucked(false);
        _router.release(eventId: eventId, semanticGroup: group);
        reservedGroup = null;
        return false;
      }
      debugPrint('Resonate voice cue starting (' + cueId + ', ' + entry['filename'].toString() + ')');
      final playbackFinished = Completer<void>();
      _activePlaybackFinished = playbackFinished;
      final playback = player.play();
      _lastCueSpokenAt[cueId] = now;
      _lastGroupSpokenAt[groupKey] = now;
      unawaited(playback.timeout(const Duration(seconds: 20)).then<void>((_) {
        debugPrint('Resonate voice cue completed (' + cueId + ')');
      }, onError: (Object error, StackTrace stack) async {
        _router.release(eventId: eventId, semanticGroup: group);
        debugPrint('Resonate voice cue failed or timed out (' + cueId + '): ' + error.toString());
        try {
          await player.stop();
        } catch (_) {}
      }).whenComplete(() async {
        _speaking = false;
        _speakingOrigin = null;
        _activePriority = 0;
        await _setMusicDucked(false);
        if (identical(_activePlaybackFinished, playbackFinished)) _activePlaybackFinished = null;
        if (!playbackFinished.isCompleted) playbackFinished.complete();
      }));
      reservedGroup = null;
      return true;
    } catch (error) {
      _speaking = false;
      _speakingOrigin = null;
      await _setMusicDucked(false);
      _logBlocked(cueId, 'playback preparation failed: ' + error.toString());
      if (reservedGroup != null) {
        _router.release(eventId: eventId, semanticGroup: reservedGroup);
      }
      debugPrint('Resonate voice cue could not start ($cueId): $error');
      return false;
    } finally {
      _requestInFlight = false;
      if (!_speaking) _activePriority = 0;
    }
  }

  VoiceCueRoute? _parseRoute(dynamic value) {
    switch (value) {
      case 'player_auto':
        return VoiceCueRoute.playerAuto;
      case 'dj_manual':
        return VoiceCueRoute.djManual;
      case 'both_contextual':
        return VoiceCueRoute.bothContextual;
      case 'shared_system':
        return VoiceCueRoute.sharedSystem;
      case 'conditional':
        return VoiceCueRoute.conditional;
      default:
        return null;
    }
  }

  VoiceCueOrigin? _parseOrigin(dynamic value) {
    switch (value) {
      case 'playerAuto':
        return VoiceCueOrigin.playerAuto;
      case 'djManual':
        return VoiceCueOrigin.djManual;
      case 'sharedSystem':
        return VoiceCueOrigin.sharedSystem;
      default:
        return null;
    }
  }

  Future<void> dispose() async {
    _generation++;
    _workspaceLifecycle?.unregister(this);
    _workspaceLifecycle = null;
    _cancelQueuedCues();
    final finished = _activePlaybackFinished;
    if (finished != null && !finished.isCompleted) finished.complete();
    _activePlaybackFinished = null;
    final player = _player;
    _player = null;
    if (player != null) await player.dispose();
    await _setMusicDucked(false);
    _musicDucking = null;
    _router.resetSession();
  }
}
