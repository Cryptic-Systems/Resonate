import 'dart:async';

import 'package:flutter/services.dart';

import '../models/song.dart';
import 'dj_transition_preview_contract.dart';
import 'resonate_diagnostics.dart';

/// Physical A/B deck telemetry published by the native DJ mixer.
class Media3DjDeckSnapshot {
  const Media3DjDeckSnapshot({
    required this.deckId,
    this.mediaId,
    this.title,
    this.artist,
    this.album,
    this.position = Duration.zero,
    this.bufferedPosition = Duration.zero,
    this.duration,
    this.isPlaying = false,
    this.playWhenReady = false,
    this.playbackState = 0,
    this.mediaItemIndex = -1,
    this.mediaItemCount = 0,
    this.volume = 0,
    this.channelGain = 1,
    this.speed = 1,
    this.pitch = 1,
    this.audioSessionId,
    this.loopActive = false,
    this.loopStart,
    this.loopEnd,
  });

  final String deckId;
  final String? mediaId;
  final String? title;
  final String? artist;
  final String? album;
  final Duration position;
  final Duration bufferedPosition;
  final Duration? duration;
  final bool isPlaying;
  final bool playWhenReady;
  final int playbackState;
  final int mediaItemIndex;
  final int mediaItemCount;
  final double volume;
  final double channelGain;
  final double speed;
  final double pitch;
  final int? audioSessionId;
  final bool loopActive;
  final Duration? loopStart;
  final Duration? loopEnd;

  factory Media3DjDeckSnapshot.fromMap(
    String deckId,
    Map<Object?, Object?> map,
  ) {
    int integer(Object? value, [int fallback = 0]) =>
        value is num && value.isFinite ? value.toInt() : fallback;
    double decimal(Object? value, [double fallback = 0]) =>
        value is num && value.isFinite ? value.toDouble() : fallback;
    String? string(Object? value) => value is String ? value : null;
    final rawDuration = map['durationMs'];
    final sessionId = integer(map['audioSessionId']);
    Duration? optionalDuration(Object? value) => value is num && value.isFinite && value >= 0
        ? Duration(milliseconds: value.toInt().clamp(0, 0x7fffffff))
        : null;
    return Media3DjDeckSnapshot(
      deckId: deckId,
      mediaId: string(map['mediaId']),
      title: string(map['title']),
      artist: string(map['artist']),
      album: string(map['album']),
      position: Duration(milliseconds: integer(map['positionMs']).clamp(0, 0x7fffffff)),
      bufferedPosition: Duration(milliseconds: integer(map['bufferedPositionMs']).clamp(0, 0x7fffffff)),
      duration: rawDuration is num && rawDuration.isFinite && rawDuration >= 0
          ? Duration(milliseconds: rawDuration.toInt().clamp(0, 0x7fffffff))
          : null,
      isPlaying: map['isPlaying'] == true,
      playWhenReady: map['playWhenReady'] == true,
      playbackState: integer(map['playbackState']),
      mediaItemIndex: integer(map['mediaItemIndex'], -1),
      mediaItemCount: integer(map['mediaItemCount']),
      volume: decimal(map['volume']).clamp(0.0, 1.0).toDouble(),
      channelGain: decimal(map['channelGain'], 1.0).clamp(0.0, 1.0).toDouble(),
      speed: decimal(map['speed'], 1.0),
      pitch: decimal(map['pitch'], 1.0),
      audioSessionId: sessionId > 0 ? sessionId : null,
      loopActive: map['loopActive'] == true,
      loopStart: optionalDuration(map['loopStartMs']),
      loopEnd: optionalDuration(map['loopEndMs']),
    );
  }
}

/// Immutable playback snapshot published by the native Media3 session.
class Media3PlaybackState {
  const Media3PlaybackState({
    required this.connected,
    required this.isPlaying,
    required this.playbackState,
    this.isBuffering = false,
    this.isCompleted = false,
    this.auxiliarySoundPlaying = false,
    this.voiceCuePlaying = false,
    required this.playWhenReady,
    required this.position,
    this.bufferedPosition = Duration.zero,
    required this.duration,
    required this.mediaId,
    required this.title,
    required this.artist,
    required this.album,
    required this.currentMediaItemIndex,
    required this.mediaItemCount,
    required this.volume,
    this.audioSessionId,
    this.standbyAudioSessionId,
    this.activeOutputRoute = const <String, Object?>{},
    this.activeDeckId = 'A',
    this.crossfadeStatus = 'idle',
    this.crossfadeProgress = 0.0,
    this.activeDeckVolume = 1.0,
    this.standbyDeckVolume = 0.0,
    this.activeDeckSpeed,
    this.activeDeckPitch,
    this.standbyDeckSpeed,
    this.standbyDeckPitch,
    this.repeatMode = 'off',
    this.shuffleModeEnabled = false,
    this.audioUnderrunCountA = 0,
    this.audioUnderrunCountB = 0,
    this.scratchDiagnosticsA = const <String, Object?>{},
    this.scratchDiagnosticsB = const <String, Object?>{},
    this.lastUnderrunDeck,
    this.lastUnderrunBufferSizeFrames = 0,
    this.lastUnderrunBufferSizeMs = 0,
    this.lastUnderrunElapsedSinceFeedMs = 0,
    this.lastUnderrunElapsedRealtimeMs = 0,
    this.lastUnderrunContext = const <String, Object?>{},
    this.lastMediaTransitionDeckId,
    this.lastMediaTransitionMediaId,
    this.lastMediaTransitionReason = -1,
    this.lastMediaTransitionReasonName = 'unknown',
    this.lastMediaTransitionElapsedRealtimeMs = 0,
    this.lastPreloadInvalidationReason,
    this.lastPreloadInvalidationElapsedRealtimeMs = 0,
    this.preloadInvalidationCount = 0,
    this.incomingMediaId,
    this.incomingReady = false,
    this.incomingPosition = Duration.zero,
    this.djDualDeckMode = false,
    this.djCrossfaderPosition = 0.5,
    this.deckA,
    this.deckB,
    this.transitionPreview = const <String, Object?>{},
    required this.hasError,
    required this.error,
  });

  final bool connected;
  final bool isPlaying;
  final int playbackState;
  final bool isBuffering;
  final bool isCompleted;
  final bool auxiliarySoundPlaying;
  final bool voiceCuePlaying;
  final bool playWhenReady;
  final Duration position;
  final Duration bufferedPosition;
  final Duration? duration;
  final String? mediaId;
  final String? title;
  final String? artist;
  final String? album;
  final int currentMediaItemIndex;
  final int mediaItemCount;
  final double volume;
  /// Active ExoPlayer audio session; can change when the crossfade decks swap.
  final int? audioSessionId;
  /// Prepared standby deck's Android audio session, when allocated.
  final int? standbyAudioSessionId;
  final Map<String, Object?> activeOutputRoute;
  /// Physical A/B deck currently promoted by the Media3 service.
  final String activeDeckId;
  /// Native A/B transition phase and independently applied physical deck gains.
  final String crossfadeStatus;
  final double crossfadeProgress;
  final double activeDeckVolume;
  final double standbyDeckVolume;
  /// Native Media3 parameters; null means the service did not report them.
  final double? activeDeckSpeed;
  final double? activeDeckPitch;
  final double? standbyDeckSpeed;
  final double? standbyDeckPitch;
  final String repeatMode;
  final bool shuffleModeEnabled;
  final int audioUnderrunCountA;
  final int audioUnderrunCountB;
  final Map<String, Object?> scratchDiagnosticsA;
  final Map<String, Object?> scratchDiagnosticsB;
  final String? lastUnderrunDeck;
  final int lastUnderrunBufferSizeFrames;
  final int lastUnderrunBufferSizeMs;
  final int lastUnderrunElapsedSinceFeedMs;
  final int lastUnderrunElapsedRealtimeMs;
  /// Physical deck/player/route snapshot captured on the underrun callback.
  final Map<String, Object?> lastUnderrunContext;
  final String? lastMediaTransitionDeckId;
  final String? lastMediaTransitionMediaId;
  final int lastMediaTransitionReason;
  final String lastMediaTransitionReasonName;
  final int lastMediaTransitionElapsedRealtimeMs;
  final String? lastPreloadInvalidationReason;
  final int lastPreloadInvalidationElapsedRealtimeMs;
  final int preloadInvalidationCount;
  final String? incomingMediaId;
  final bool incomingReady;
  final Duration incomingPosition;
  final bool djDualDeckMode;
  final double djCrossfaderPosition;
  final Media3DjDeckSnapshot? deckA;
  final Media3DjDeckSnapshot? deckB;
  /// Native telemetry for the isolated Transition Studio preview decks.
  final Map<String, Object?> transitionPreview;
  final bool hasError;
  final String? error;

  factory Media3PlaybackState.fromMap(Map<Object?, Object?> map) {
    int integerValue(Object? value, [int fallback = 0]) =>
        value is num && value.isFinite ? value.toInt() : fallback;
    double doubleValue(Object? value, [double fallback = 1.0]) =>
        value is num && value.isFinite ? value.toDouble() : fallback;
    double? nullableDoubleValue(Object? value) =>
        value is num && value.isFinite ? value.toDouble() : null;
    bool boolValue(Object? value) => value == true;
    String? stringValue(Object? value) => value is String ? value : null;

    final rawDuration = map['durationMs'];
    final rawAudioDiagnostics = map['audioDiagnostics'];
    final rawDeckA = map['deckA'];
    final rawActiveOutputRoute = map['activeOutputRoute'];
    final rawDeckB = map['deckB'];
    final rawTransitionPreview = map['transitionPreview'];
    final audioDiagnostics = rawAudioDiagnostics is Map
        ? Map<Object?, Object?>.from(rawAudioDiagnostics)
        : const <Object?, Object?>{};
    Map<String, Object?> diagnosticMap(Object? value) => value is Map
        ? Map<String, Object?>.from(value)
        : const <String, Object?>{};
    final activeOutputRoute = diagnosticMap(rawActiveOutputRoute);
    return Media3PlaybackState(
      connected: boolValue(map['connected']),
      isPlaying: boolValue(map['isPlaying']),
      playbackState: integerValue(map['playbackState']),
      isBuffering: boolValue(map['isBuffering']),
      isCompleted: boolValue(map['isCompleted']),
      auxiliarySoundPlaying: boolValue(map['auxiliarySoundPlaying']),
      voiceCuePlaying: boolValue(map['voiceCuePlaying']),
      playWhenReady: boolValue(map['playWhenReady']),
      position: Duration(
        milliseconds: integerValue(map['positionMs']).clamp(0, 0x7fffffff).toInt(),
      ),
      bufferedPosition: Duration(
        milliseconds: integerValue(map['bufferedPositionMs'])
            .clamp(0, 0x7fffffff)
            .toInt(),
      ),
      duration: rawDuration is num &&
              rawDuration.isFinite &&
              rawDuration >= 0
          ? Duration(milliseconds: rawDuration.toInt().clamp(0, 0x7fffffff).toInt())
          : null,
      mediaId: stringValue(map['mediaId']),
      title: stringValue(map['title']),
      artist: stringValue(map['artist']),
      album: stringValue(map['album']),
      currentMediaItemIndex: integerValue(map['currentMediaItemIndex'], -1),
      mediaItemCount: integerValue(map['mediaItemCount']),
      volume: doubleValue(map['volume']).clamp(0.0, 1.0).toDouble(),
      audioSessionId: integerValue(map['audioSessionId'], 0) > 0
          ? integerValue(map['audioSessionId'])
          : null,
      standbyAudioSessionId: integerValue(map['standbyAudioSessionId'], 0) > 0
          ? integerValue(map['standbyAudioSessionId'])
          : null,
      activeOutputRoute: activeOutputRoute,
      activeDeckId: map['activeDeckId'] == 'B' ? 'B' : 'A',
      crossfadeStatus: const {
        'idle', 'preparing', 'waiting_ready', 'ready', 'starting',
        'fading', 'completed', 'cancelled', 'incoming_error',
      }.contains(map['crossfadeStatus'])
          ? map['crossfadeStatus'] as String
          : 'idle',
      crossfadeProgress: doubleValue(map['crossfadeProgress'], 0.0)
          .clamp(0.0, 1.0).toDouble(),
      activeDeckVolume: doubleValue(map['activeDeckVolume'])
          .clamp(0.0, 1.0).toDouble(),
      standbyDeckVolume: doubleValue(map['standbyDeckVolume'], 0.0)
          .clamp(0.0, 1.0).toDouble(),
      activeDeckSpeed: nullableDoubleValue(map['activeSpeed']),
      activeDeckPitch: nullableDoubleValue(map['activePitch']),
      standbyDeckSpeed: nullableDoubleValue(map['standbySpeed']),
      standbyDeckPitch: nullableDoubleValue(map['standbyPitch']),
      repeatMode: const {'off', 'one', 'all'}.contains(map['repeatMode'])
          ? map['repeatMode'] as String
          : 'off',
      shuffleModeEnabled: boolValue(map['shuffleModeEnabled']),
      audioUnderrunCountA: integerValue(audioDiagnostics['underrunCountA']),
      audioUnderrunCountB: integerValue(audioDiagnostics['underrunCountB']),
      scratchDiagnosticsA: diagnosticMap(audioDiagnostics['scratchDeckA']),
      scratchDiagnosticsB: diagnosticMap(audioDiagnostics['scratchDeckB']),
      lastUnderrunDeck: stringValue(audioDiagnostics['lastUnderrunDeck']),
      lastUnderrunBufferSizeFrames: integerValue(audioDiagnostics['lastUnderrunBufferSizeFrames']),
      lastUnderrunBufferSizeMs: integerValue(audioDiagnostics['lastUnderrunBufferSizeMs']),
      lastUnderrunElapsedSinceFeedMs: integerValue(audioDiagnostics['lastUnderrunElapsedSinceFeedMs']),
      lastUnderrunElapsedRealtimeMs: integerValue(audioDiagnostics['lastUnderrunElapsedRealtimeMs']),
      lastUnderrunContext: diagnosticMap(audioDiagnostics['lastUnderrunContext']),
      lastMediaTransitionDeckId: stringValue(map['lastMediaTransitionDeckId']),
      lastMediaTransitionMediaId: stringValue(map['lastMediaTransitionMediaId']),
      lastMediaTransitionReason: integerValue(map['lastMediaTransitionReason'], -1),
      lastMediaTransitionReasonName: stringValue(map['lastMediaTransitionReasonName']) ?? 'unknown',
      lastMediaTransitionElapsedRealtimeMs: integerValue(map['lastMediaTransitionElapsedRealtimeMs']),
      lastPreloadInvalidationReason: stringValue(map['lastPreloadInvalidationReason']),
      lastPreloadInvalidationElapsedRealtimeMs: integerValue(map['lastPreloadInvalidationElapsedRealtimeMs']),
      preloadInvalidationCount: integerValue(map['preloadInvalidationCount']),
      incomingMediaId: stringValue(map['incomingMediaId']),
      incomingReady: boolValue(map['incomingReady']),
      incomingPosition: Duration(milliseconds: integerValue(map['incomingPositionMs']).clamp(0, 0x7fffffff).toInt()),
      djDualDeckMode: boolValue(map['djDualDeckMode']),
      djCrossfaderPosition: doubleValue(map['djCrossfaderPosition'], 0.5).clamp(0.0, 1.0).toDouble(),
      deckA: rawDeckA is Map
          ? Media3DjDeckSnapshot.fromMap('A', Map<Object?, Object?>.from(rawDeckA))
          : null,
      deckB: rawDeckB is Map
          ? Media3DjDeckSnapshot.fromMap('B', Map<Object?, Object?>.from(rawDeckB))
          : null,
      transitionPreview: diagnosticMap(rawTransitionPreview),
      hasError: boolValue(map['hasError']),
      error: stringValue(map['error']),
    );
  }
}

/// Typed command/state boundary for native Media3 playback.
/// Detects abrupt gain changes on the same physical Media3 deck.
///
/// Logical active/standby gain fields are deliberately not compared here:
/// those roles swap at native promotion and can produce a large apparent
/// delta even when neither physical Media3 decoder changed its output gain.
class Media3PhysicalGainDiagnostics {
  static const double defaultThreshold = 0.35;
  static const Set<String> _transitionStates = <String>{
    'starting',
    'fading',
    'completed',
  };

  static Map<String, Object?>? detect(
    Media3PlaybackState previous,
    Media3PlaybackState current, {
    double threshold = defaultThreshold,
  }) {
    if (!threshold.isFinite || threshold <= 0 || threshold > 1) {
      throw ArgumentError.value(threshold, 'threshold');
    }
    final transitionObserved =
        _transitionStates.contains(previous.crossfadeStatus) ||
        _transitionStates.contains(current.crossfadeStatus);
    if (!transitionObserved) return null;

    final previousDecks = <String, Media3DjDeckSnapshot?>{
      'A': previous.deckA,
      'B': previous.deckB,
    };
    final currentDecks = <String, Media3DjDeckSnapshot?>{
      'A': current.deckA,
      'B': current.deckB,
    };
    final changes = <String, Object?>{};
    for (final deckId in const <String>['A', 'B']) {
      final before = previousDecks[deckId];
      final after = currentDecks[deckId];
      if (before == null ||
          after == null ||
          before.audioSessionId == null ||
          before.audioSessionId != after.audioSessionId) {
        continue;
      }
      final delta = (after.volume - before.volume).abs();
      if (delta >= threshold) {
        changes[deckId] = <String, Object?>{
          'gainBefore': before.volume,
          'gainAfter': after.volume,
          'gainDelta': delta,
          'audioSessionId': before.audioSessionId,
          'mediaIdBefore': before.mediaId,
          'mediaIdAfter': after.mediaId,
        };
      }
    }
    if (changes.isEmpty) return null;
    return <String, Object?>{
      'physicalDeckChanges': changes,
      'threshold': threshold,
      'previousActiveDeckId': previous.activeDeckId,
      'activeDeckId': current.activeDeckId,
      'activeRoleChanged': previous.activeDeckId != current.activeDeckId,
      'crossfadeStatusBefore': previous.crossfadeStatus,
      'crossfadeStatus': current.crossfadeStatus,
      'crossfadeProgress': current.crossfadeProgress,
      'positionMs': current.position.inMilliseconds,
      'mediaId': current.mediaId,
    };
  }
}

class Media3PlaybackClient {
  static const EventChannel _defaultEventChannel =
      EventChannel('com.aetherion.resonate/media3_events');
  static final Stream<dynamic> _defaultEventStream =
      _defaultEventChannel.receiveBroadcastStream();

  Media3PlaybackClient({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    bool recordDiagnostics = true,
  })  : _methodChannel = methodChannel ??
            const MethodChannel('com.aetherion.resonate/media3'),
        _eventChannel = eventChannel ?? _defaultEventChannel,
        _recordDiagnosticsEnabled = recordDiagnostics;

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final bool _recordDiagnosticsEnabled;
  Media3PlaybackState? _lastObservedState;
  int _previewSessionId = 0;

  Stream<Media3PlaybackState> get states =>
      (identical(_eventChannel, _defaultEventChannel)
              ? _defaultEventStream
              : _eventChannel.receiveBroadcastStream())
      .where((event) => event is Map)
      .map((event) {
        final state = Media3PlaybackState.fromMap(
          Map<Object?, Object?>.from(event as Map),
        );
        if (_recordDiagnosticsEnabled) _recordNativeDiagnostics(state);
        return state;
      });

  void _recordNativeDiagnostics(Media3PlaybackState state) {
    final previous = _lastObservedState;
    if (previous != null) {
      if (state.lastMediaTransitionElapsedRealtimeMs > 0 &&
          state.lastMediaTransitionElapsedRealtimeMs !=
              previous.lastMediaTransitionElapsedRealtimeMs) {
        unawaited(ResonateDiagnostics.record('media3_media_item_transition', {
          'deckId': state.lastMediaTransitionDeckId,
          'mediaId': state.lastMediaTransitionMediaId,
          'reasonCode': state.lastMediaTransitionReason,
          'reason': state.lastMediaTransitionReasonName,
          'nativeElapsedRealtimeMs': state.lastMediaTransitionElapsedRealtimeMs,
          'positionMs': state.position.inMilliseconds,
          'activeDeckId': state.activeDeckId,
          'repeatMode': state.repeatMode,
          'crossfadeStatus': state.crossfadeStatus,
          'crossfadeProgress': state.crossfadeProgress,
        }));
      }
      if (state.lastPreloadInvalidationElapsedRealtimeMs > 0 &&
          state.lastPreloadInvalidationElapsedRealtimeMs !=
              previous.lastPreloadInvalidationElapsedRealtimeMs) {
        unawaited(ResonateDiagnostics.record('media3_preload_invalidated', {
          'reason': state.lastPreloadInvalidationReason ?? 'unknown',
          'invalidationCount': state.preloadInvalidationCount,
          'nativeElapsedRealtimeMs': state.lastPreloadInvalidationElapsedRealtimeMs,
          'activeMediaId': state.mediaId,
          'incomingMediaId': state.incomingMediaId,
          'activeDeckId': state.activeDeckId,
          'crossfadeStatus': state.crossfadeStatus,
          'crossfadeProgress': state.crossfadeProgress,
        }));
      }
      if (state.repeatMode != previous.repeatMode) {
        unawaited(ResonateDiagnostics.record('media3_repeat_mode_observed', {
          'previousMode': previous.repeatMode,
          'observedMode': state.repeatMode,
          'mediaId': state.mediaId,
          'positionMs': state.position.inMilliseconds,
          'activeDeckId': state.activeDeckId,
          'crossfadeStatus': state.crossfadeStatus,
          'crossfadeProgress': state.crossfadeProgress,
        }));
      }

      void recordScratchDiagnostics(
        String deckId,
        Map<String, Object?> current,
        Map<String, Object?> prior,
      ) {
        const statusKeys = <String>[
          'processorPresent',
          'scratchRenderingEnabled',
          'configured',
          'historyWarm',
          'historyMonotonic',
          'scratchRenderFaulted',
          'lastControlActive',
        ];
        int count(Map<String, Object?> values, String key) =>
            (values[key] as num?)?.toInt() ?? 0;
        final statusChanged = statusKeys.any((key) => current[key] != prior[key]);
        final firstRender = count(current, 'renderedBlocks') > 0 &&
            count(prior, 'renderedBlocks') == 0;
        final firstFallback = count(current, 'activeRenderFallbacks') > 0 &&
            count(prior, 'activeRenderFallbacks') == 0;
        final firstProtectedRejection =
            count(current, 'protectedAppendRejections') > 0 &&
                count(prior, 'protectedAppendRejections') == 0;
        if (!statusChanged &&
            !firstRender &&
            !firstFallback &&
            !firstProtectedRejection) {
          return;
        }
        unawaited(ResonateDiagnostics.record('media3_dj_scratch_audio_state', {
          'deckId': deckId,
          'mediaId': state.mediaId,
          'positionMs': state.position.inMilliseconds,
          'activeDeckId': state.activeDeckId,
          'processorPresent': current['processorPresent'],
          'scratchRenderingEnabled': current['scratchRenderingEnabled'],
          'configured': current['configured'],
          'historyWarm': current['historyWarm'],
          'historyMonotonic': current['historyMonotonic'],
          'scratchRenderFaulted': current['scratchRenderFaulted'],
          'lastControlActive': current['lastControlActive'],
          'renderedBlocks': count(current, 'renderedBlocks'),
          'windowRenderedBlocks': count(current, 'windowRenderedBlocks'),
          'ringRenderedBlocks': count(current, 'ringRenderedBlocks'),
          'activeControlBlocks': count(current, 'activeControlBlocks'),
          'windowCacheMisses': count(current, 'windowCacheMisses'),
          'activeRenderFallbacks': count(current, 'activeRenderFallbacks'),
          'protectedAppendRejections':
              count(current, 'protectedAppendRejections'),
          'timestampMatches': count(current, 'timestampMatches'),
          'timestampMisses': count(current, 'timestampMisses'),
          'ringAvailableFrames': count(current, 'ringAvailableFrames'),
          'ringCapacityFrames': count(current, 'ringCapacityFrames'),
          'lastControlVelocity': current['lastControlVelocity'],
          'lastControlAnchorMediaTimeUs': current['lastControlAnchorMediaTimeUs'],
          'historyOldestMediaTimeUs': current['historyOldestMediaTimeUs'],
          'historyNewestMediaTimeUs': current['historyNewestMediaTimeUs'],
          'historyLatestContiguousStartMediaTimeUs':
              current['historyLatestContiguousStartMediaTimeUs'],
          'cursorMediaTimeUs': current['cursorMediaTimeUs'],
          'scratchRecoveryMode': current['scratchRecoveryMode'],
        }));
      }

      recordScratchDiagnostics(
        'A',
        state.scratchDiagnosticsA,
        previous.scratchDiagnosticsA,
      );
      recordScratchDiagnostics(
        'B',
        state.scratchDiagnosticsB,
        previous.scratchDiagnosticsB,
      );

      final newUnderrunsA = state.audioUnderrunCountA - previous.audioUnderrunCountA;
      final newUnderrunsB = state.audioUnderrunCountB - previous.audioUnderrunCountB;
      if (newUnderrunsA > 0 || newUnderrunsB > 0) {
        unawaited(ResonateDiagnostics.record('media3_audio_underrun', {
          'countDeltaA': newUnderrunsA.clamp(0, 1000),
          'countDeltaB': newUnderrunsB.clamp(0, 1000),
          'totalCountA': state.audioUnderrunCountA,
          'totalCountB': state.audioUnderrunCountB,
          'lastDeck': state.lastUnderrunDeck,
          'bufferSizeFrames': state.lastUnderrunBufferSizeFrames,
          'bufferSizeMs': state.lastUnderrunBufferSizeMs,
          'elapsedSinceLastFeedMs': state.lastUnderrunElapsedSinceFeedMs,
          'nativeElapsedRealtimeMs': state.lastUnderrunElapsedRealtimeMs,
          'positionMs': state.position.inMilliseconds,
          'mediaId': state.mediaId,
          'activeDeckId': state.activeDeckId,
          'crossfadeStatus': state.crossfadeStatus,
          'crossfadeProgress': state.crossfadeProgress,
          'activeDeckVolume': state.activeDeckVolume,
          'standbyDeckVolume': state.standbyDeckVolume,
          'isBuffering': state.isBuffering,
          'audioSessionId': state.audioSessionId,
          'standbyAudioSessionId': state.standbyAudioSessionId,
          'underrunContext': state.lastUnderrunContext,
        }));
      }

      final physicalGainChange =
          Media3PhysicalGainDiagnostics.detect(previous, state);
      if (physicalGainChange != null) {
        unawaited(ResonateDiagnostics.record(
          'media3_crossfade_physical_gain_discontinuity',
          physicalGainChange,
        ));
      }

      if (state.hasError &&
          (!previous.hasError || state.error != previous.error)) {
        unawaited(ResonateDiagnostics.record('media3_player_error', {
          'error': state.error,
          'mediaId': state.mediaId,
          'positionMs': state.position.inMilliseconds,
          'activeDeckId': state.activeDeckId,
          'crossfadeStatus': state.crossfadeStatus,
          'playbackState': state.playbackState,
        }));
      }
    }
    _lastObservedState = state;
  }

  Future<void> setSource(Uri uri) async {
    if (!uri.hasScheme) {
      throw ArgumentError.value(uri, 'uri', 'A URI with a scheme is required.');
    }
    await _invokeAccepted(
      'setSource',
      <String, Object>{'uri': uri.toString()},
    );
  }

  /// Loads a native Media3 queue and selects [startIndex] as the active item.
  /// Queue items are immutable metadata + URI descriptors; native Player objects
  /// never cross the Flutter boundary.
  Future<void> setQueue(
    List<Media3QueueItem> items, {
    int startIndex = 0,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError.value(items, 'items', 'Queue must not be empty.');
    }
    if (startIndex < 0 || startIndex >= items.length) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Must point to an item in the queue.');
    }
    await _invokeAccepted(
      'setQueue',
      <String, Object>{
        'items': items.map((item) => item.toMap()).toList(growable: false),
        'startIndex': startIndex,
      },
    );
  }

  /// Reconciles a live queue edit while preserving the currently playing item
  /// when possible. An empty list is treated as an explicit queue clear.
  Future<void> synchronizeQueue(List<Media3QueueItem> items) async {
    if (items.isEmpty) {
      await clearQueue();
      return;
    }
    final mappedItems = items.map((item) => item.toMap()).toList(growable: false);
    await _invokeAccepted(
      'synchronizeQueue',
      <String, Object>{'items': mappedItems},
    );
  }

  /// Clears the active queue and any prepared crossfade deck.
  Future<void> clearQueue() => _command('clearQueue');

  Future<void> skipToNext() => _command('skipToNext');
  Future<void> skipToPrevious() => _command('skipToPrevious');

  Future<void> setRepeatMode(String mode) async {
    if (!const {'off', 'one', 'all'}.contains(mode)) {
      throw ArgumentError.value(mode, 'mode', 'Must be off, one, or all.');
    }
    await _invokeAccepted(
      'setRepeatMode',
      <String, Object>{'mode': mode},
    );
  }

  Future<void> setShuffleMode(bool enabled) async {
    await _invokeAccepted(
      'setShuffleMode',
      <String, Object>{'enabled': enabled},
    );
  }

  Future<void> play() => _command('play');
  Future<void> pause() => _command('pause');
  Future<void> stop() => _command('stop');

  Future<void> seekTo(Duration position) async {
    if (position.isNegative) {
      throw ArgumentError.value(position, 'position', 'Must not be negative.');
    }
    await _invokeAccepted(
      'seekTo',
      <String, Object>{'positionMs': position.inMilliseconds},
    );
  }

  Future<void> setPlaybackSpeed(double speed) async {
    if (!speed.isFinite || speed < 0.5 || speed > 2.0) {
      throw ArgumentError.value(speed, 'speed', 'Must be finite and between 0.5 and 2.0.');
    }
    await _invokeAccepted('setPlaybackSpeed', <String, Object>{'speed': speed});
  }

  Future<void> setPlaybackPitch(double pitch) async {
    if (!pitch.isFinite || pitch < 0.5 || pitch > 2.0) {
      throw ArgumentError.value(pitch, 'pitch', 'Must be finite and between 0.5 and 2.0.');
    }
    await _invokeAccepted('setPlaybackPitch', <String, Object>{'pitch': pitch});
  }

  Future<void> setDeckPlaybackParameters({
    required double activeSpeed,
    required double activePitch,
    required double standbySpeed,
    required double standbyPitch,
  }) async {
    final values = <String, double>{
      'activeSpeed': activeSpeed,
      'activePitch': activePitch,
      'standbySpeed': standbySpeed,
      'standbyPitch': standbyPitch,
    };
    for (final entry in values.entries) {
      if (!entry.value.isFinite || entry.value < 0.5 || entry.value > 2.0) {
        throw ArgumentError.value(
          entry.value, entry.key, 'Must be finite and between 0.5 and 2.0.',
        );
      }
    }
    await _invokeAccepted('setDeckPlaybackParameters', values);
  }

  Future<void> setDeckPlaybackSpeeds({
    required double activeSpeed,
    required double standbySpeed,
  }) async {
    for (final entry in <String, double>{
      'activeSpeed': activeSpeed,
      'standbySpeed': standbySpeed,
    }.entries) {
      if (!entry.value.isFinite || entry.value < 0.5 || entry.value > 2.0) {
        throw ArgumentError.value(
          entry.value,
          entry.key,
          'Must be finite and between 0.5 and 2.0.',
        );
      }
    }
    await _invokeAccepted('setDeckPlaybackSpeeds', <String, Object>{
      'activeSpeed': activeSpeed,
      'standbySpeed': standbySpeed,
    });
  }

  /// Applies a bounded, temporary pairwise level trim to the logical decks.
  /// This is independent of master volume, track leveling and manual channel gain.
  Future<void> setAutomaticDjPairGains({
    required double activeGain,
    required double standbyGain,
  }) async {
    for (final entry in <String, double>{
      'activeGain': activeGain,
      'standbyGain': standbyGain,
    }.entries) {
      if (!entry.value.isFinite || entry.value < 0.5 || entry.value > 1.4126) {
        throw ArgumentError.value(
          entry.value,
          entry.key,
          'Must be finite and between 0.5 (-6 dB) and 1.4126 (+3 dB).',
        );
      }
    }
    await _invokeAccepted('setAutomaticDjPairGains', <String, Object>{
      'activeGain': activeGain,
      'standbyGain': standbyGain,
    });
  }

  Future<void> clearAutomaticDjPairGains() async {
    await _invokeAccepted('clearAutomaticDjPairGains', const <String, Object>{});
  }

  /// Applies a temporary EQ curve to one logical deck. The native DSP
  /// registry composes this overlay with the persistent Resonate EQ curve.
  Future<void> setDeckEqOverlay({
    required String deck,
    required List<double> centersHz,
    required List<double> gainsDb,
  }) async {
    if (deck != 'active' && deck != 'standby') {
      throw ArgumentError.value(deck, 'deck', 'Must be active or standby.');
    }
    if (centersHz.isEmpty || centersHz.length != gainsDb.length ||
        centersHz.length > 31) {
      throw ArgumentError('EQ overlay requires 1–31 matching frequency/gain bands.');
    }
    for (var i = 0; i < centersHz.length; i++) {
      final frequency = centersHz[i];
      final gain = gainsDb[i];
      if (!frequency.isFinite || frequency < 20.0 || frequency > 20000.0) {
        throw ArgumentError.value(frequency, 'centersHz[$i]', 'Must be 20–20000 Hz.');
      }
      if (!gain.isFinite || gain < -12.0 || gain > 12.0) {
        throw ArgumentError.value(gain, 'gainsDb[$i]', 'Must be -12–12 dB.');
      }
      if (i > 0 && frequency <= centersHz[i - 1]) {
        throw ArgumentError.value(frequency, 'centersHz[$i]', 'Frequencies must be strictly increasing.');
      }
    }
    await _invokeAccepted('setDeckEqOverlay', <String, Object>{
      'deck': deck,
      'centersHz': centersHz,
      'gainsDb': gainsDb,
    });
  }

  Future<void> clearDeckEqOverlay({required String deck}) async {
    if (deck != 'active' && deck != 'standby') {
      throw ArgumentError.value(deck, 'deck', 'Must be active or standby.');
    }
    await _invokeAccepted('clearDeckEqOverlay', <String, Object>{'deck': deck});
  }

  /// Auditions two clipped music segments on isolated DSP-enabled preview decks.
  Future<void> previewTransition({
    required Uri outgoingUri, required Uri incomingUri,
    required Duration outgoingStart, required Duration incomingStart,
    required Duration duration, required String strategy, required String mode,
    Uri? sfxUri,
    Duration sfxDuration = Duration.zero,
    Duration sfxTriggerOffset = Duration.zero,
    double sfxGain = 0.08,
    Duration sfxFadeIn = const Duration(milliseconds: 80),
    Duration sfxFadeOut = const Duration(milliseconds: 300),
  }) async {
    bool supported(Uri uri) => uri.hasScheme &&
        const {'asset', 'file', 'content', 'http', 'https'}.contains(uri.scheme);
    if (!DjTransitionPreviewContract.supportsStrategyName(strategy)) {
      throw ArgumentError.value(strategy, 'strategy', 'Unsupported transition preview strategy.');
    }
    if (!supported(outgoingUri) || !supported(incomingUri)) {
      throw ArgumentError('Both preview tracks must use supported media URIs.');
    }
    if (!const {'transition', 'outgoing', 'incoming'}.contains(mode)) {
      throw ArgumentError.value(mode, 'mode', 'Must be transition, outgoing or incoming.');
    }
    if (outgoingStart.isNegative || incomingStart.isNegative ||
        duration < const Duration(seconds: 2) || duration > const Duration(seconds: 15)) {
      throw ArgumentError('Preview cues must be non-negative and blend duration must be 2–15 seconds.');
    }
    if (sfxUri != null) {
      if (!supported(sfxUri) || mode != 'transition' ||
          sfxDuration <= Duration.zero ||
          sfxDuration > const Duration(seconds: 30) ||
          sfxTriggerOffset.isNegative ||
          sfxTriggerOffset >= duration || !sfxGain.isFinite ||
          sfxGain < 0.0 || sfxGain > 0.12 || sfxFadeIn.isNegative ||
          sfxFadeOut.isNegative || sfxFadeIn > sfxDuration ||
          sfxFadeOut > sfxDuration ||
          sfxFadeIn + sfxFadeOut > sfxDuration) {
        throw ArgumentError('Preview SFX requires a supported URI, a trigger inside the transition, a positive duration, valid gain and non-negative fades.');
      }
    }
    final sessionId = ++_previewSessionId;
    await _invokeAccepted('previewTransition', <String, Object>{
      'sessionId': sessionId,
      'outgoingUri': outgoingUri.toString(), 'incomingUri': incomingUri.toString(),
      'outgoingStartMs': outgoingStart.inMilliseconds,
      'incomingStartMs': incomingStart.inMilliseconds, 'durationMs': duration.inMilliseconds,
      'strategy': strategy, 'mode': mode,
      if (sfxUri != null) 'sfxUri': sfxUri.toString(),
      if (sfxUri != null) 'sfxDurationMs': sfxDuration.inMilliseconds,
      if (sfxUri != null) 'sfxTriggerOffsetMs': sfxTriggerOffset.inMilliseconds,
      if (sfxUri != null) 'sfxGain': sfxGain,
      if (sfxUri != null) 'sfxFadeInMs': sfxFadeIn.inMilliseconds,
      if (sfxUri != null) 'sfxFadeOutMs': sfxFadeOut.inMilliseconds,
    });
  }

  int _requirePreviewSessionId() {
    if (_previewSessionId <= 0) {
      throw StateError('No isolated transition preview session is active.');
    }
    return _previewSessionId;
  }

  Future<void> pauseTransitionPreview() => _invokeAccepted(
        'pauseTransitionPreview', <String, Object>{'sessionId': _requirePreviewSessionId()});

  Future<void> resumeTransitionPreview() => _invokeAccepted(
        'resumeTransitionPreview', <String, Object>{'sessionId': _requirePreviewSessionId()});

  Future<void> seekTransitionPreview(Duration position) async {
    if (position.isNegative) {
      throw ArgumentError.value(position, 'position', 'Preview position must be non-negative.');
    }
    await _invokeAccepted('seekTransitionPreview', <String, Object>{
      'sessionId': _requirePreviewSessionId(),
      'positionMs': position.inMilliseconds,
    });
  }

  Future<void> stopTransitionPreview() async {
    final sessionId = _previewSessionId;
    _previewSessionId++;
    await _invokeAccepted('stopTransitionPreview', <String, Object>{
      'sessionId': sessionId,
    });
  }

  /// Plays a short sample through the service-owned auxiliary Media3 player.
  /// The main queue, MediaSession and audio-focus owner remain unchanged.
  Future<void> playAuxiliarySound(
    Uri uri, {
    required double volume,
    Duration startPosition = Duration.zero,
    Duration? endPosition,
  }) async {
    if (!uri.hasScheme ||
        !const {'asset', 'file', 'content', 'http', 'https'}.contains(uri.scheme)) {
      throw ArgumentError.value(uri, 'uri', 'A supported media URI is required.');
    }
    if (!volume.isFinite || volume < 0.0 || volume > 1.0) {
      throw ArgumentError.value(volume, 'volume', 'Must be finite and between 0 and 1.');
    }
    if (startPosition.isNegative ||
        (endPosition != null && (endPosition.isNegative || endPosition <= startPosition))) {
      throw ArgumentError('Auxiliary clip end must be greater than its non-negative start.');
    }
    await _invokeAccepted('playAuxiliarySound', <String, Object>{
      'uri': uri.toString(),
      'volume': volume,
      'startPositionMs': startPosition.inMilliseconds,
      if (endPosition != null) 'endPositionMs': endPosition.inMilliseconds,
    });
  }

  Future<void> playVoiceCueSound(Uri uri, {double volume = 1.0}) async {
    if (!uri.hasScheme || !volume.isFinite || volume < 0.0 || volume > 1.0) {
      throw ArgumentError('Voice cue requires a supported URI and volume between 0 and 1.');
    }
    await _invokeAccepted('playVoiceCueSound', <String, Object>{
      'uri': uri.toString(),
      'volume': volume,
    });
  }

  Future<void> stopVoiceCueSound() => _command('stopVoiceCueSound');

  Future<void> setAuxiliarySoundVolume(double volume) async {
    if (!volume.isFinite || volume < 0.0 || volume > 1.0) {
      throw ArgumentError.value(volume, 'volume', 'Must be finite and between 0 and 1.');
    }
    await _invokeAccepted('setAuxiliarySoundVolume', <String, Object>{'volume': volume});
  }

  Future<void> stopAuxiliarySound() => _command('stopAuxiliarySound');

  /// Controls whether the Media3 active deck requests Android audio focus.
  /// Disable only when another playback owner has explicitly taken over focus.
  Future<void> setAudioFocusHandling(bool enabled) async {
    await _invokeAccepted(
      "setAudioFocusHandling",
      <String, Object>{"enabled": enabled},
    );
  }

  /// Enables the persistent physical A/B deck lifecycle for Resonatix DJ.
  Future<void> enableDjDualDeckMode() => _command('enableDjDualDeckMode');

  /// Returns to Player's rolling active/standby lifecycle.
  Future<void> disableDjDualDeckMode() => _command('disableDjDualDeckMode');

  /// Applies the operator's physical A/B crossfader position (0 = A, 1 = B).
  Future<void> setDjCrossfader(double position) async {
    if (!position.isFinite || position < 0.0 || position > 1.0) {
      throw ArgumentError.value(
        position,
        'position',
        'Must be finite and between 0 and 1.',
      );
    }
    await _invokeAccepted(
      'setDjCrossfader',
      <String, Object>{'position': position},
    );
  }

  /// Sets one physical deck's channel gain independently of the crossfader.
  Future<void> setDjDeckChannelGain({
    required String deckId,
    required double gain,
  }) async {
    _validatePhysicalDeck(deckId);
    if (!gain.isFinite || gain < 0.0 || gain > 1.0) {
      throw ArgumentError.value(gain, 'gain', 'Must be finite and between 0 and 1.');
    }
    await _invokeAccepted('setDjDeckChannelGain', <String, Object>{
      'deckId': deckId,
      'gain': gain,
    });
  }

  /// Loads an isolated queue into one physical DJ deck without touching the other.
  Future<void> loadDjDeck(
    String deckId,
    List<Media3QueueItem> items, {
    int startIndex = 0,
  }) async {
    if (deckId != 'A' && deckId != 'B') {
      throw ArgumentError.value(deckId, 'deckId', 'Must be A or B.');
    }
    if (items.isEmpty || startIndex < 0 || startIndex >= items.length) {
      throw ArgumentError('A non-empty deck queue and valid start index are required.');
    }
    await _invokeAccepted('loadDjDeck', <String, Object>{
      'deckId': deckId,
      'items': items.map((item) => item.toMap()).toList(growable: false),
      'startIndex': startIndex,
    });
  }

  Future<void> playDjDeck(String deckId) async {
    _validatePhysicalDeck(deckId);
    await _invokeAccepted('playDjDeck', <String, Object>{'deckId': deckId});
  }

  Future<void> pauseDjDeck(String deckId) async {
    _validatePhysicalDeck(deckId);
    await _invokeAccepted('pauseDjDeck', <String, Object>{'deckId': deckId});
  }

  Future<void> seekDjDeck({
    required String deckId,
    required Duration position,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (position.isNegative || expectedMediaId.trim().isEmpty) {
      throw ArgumentError('A nonnegative position and expected media identity are required.');
    }
    await _invokeAccepted('seekDjDeck', <String, Object>{
      'deckId': deckId,
      'positionMs': position.inMilliseconds,
      'expectedMediaId': expectedMediaId,
    });
  }

  /// Starts bounded post-DSP tail capture for a physical deck before scratch release.
  Future<void> beginDjScratchReleaseCapture({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty) {
      throw ArgumentError.value(expectedMediaId, 'expectedMediaId', 'Must not be empty.');
    }
    await _invokeAccepted('beginDjScratchReleaseCapture', <String, Object>{
      'deckId': deckId,
      'expectedMediaId': expectedMediaId,
    });
  }

  /// Transfers the sealed PCM tail asynchronously; native code performs the
  /// AudioTrack write/drain on its dedicated control worker.
  Future<void> transferDjScratchReleaseTail({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty) {
      throw ArgumentError.value(expectedMediaId, 'expectedMediaId', 'Must not be empty.');
    }
    final outcome = await _methodChannel.invokeMethod<String>(
      'transferDjScratchReleaseTail',
      <String, Object>{
        'deckId': deckId,
        'expectedMediaId': expectedMediaId,
      },
    );
    if (outcome != 'READY_FOR_RELEASE') {
      throw PlatformException(
        code: 'DJ_SCRATCH_RELEASE_FAILED',
        message: 'Native scratch release did not establish a ready handoff.',
        details: outcome,
      );
    }
  }

  /// Seeks once to the frozen platter cursor. Native service then waits for a
  /// fresh, timestamp-aligned post-seek PCM block and owns the gain ramp.
  Future<void> requestDjScratchRelease({
    required String deckId,
    required String expectedMediaId,
    required Duration cursor,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty || cursor.isNegative) {
      throw ArgumentError('Scratch release requires a track identity and nonnegative cursor.');
    }
    // The native transfer call drains the bounded tail on its worker.
    // Wait for the explicit DRAINED phase before asking the lifecycle to seek
    // and rejoin Media3; a fixed delay is not sufficient.
    var drained = false;
    for (var attempt = 0; attempt < 120; attempt++) {
      drained = await _methodChannel.invokeMethod<bool>(
        'isDjScratchReleaseDrained',
        <String, Object>{
          'deckId': deckId,
          'expectedMediaId': expectedMediaId,
        },
      ) == true;
      if (drained) break;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    if (!drained) {
      throw TimeoutException('Native scratch release tail did not drain in time.');
    }
    final outcome = await _methodChannel.invokeMethod<String>(
      'requestDjScratchRelease',
      <String, Object>{
        'deckId': deckId,
        'expectedMediaId': expectedMediaId,
        'cursorMediaTimeUs': cursor.inMicroseconds,
      },
    );
    if (outcome != 'WAITING_FOR_PCM_ALIGNMENT') {
      throw PlatformException(
        code: 'DJ_SCRATCH_RELEASE_REJECTED',
        message: 'Native scratch release did not accept the seek handoff.',
        details: outcome,
      );
    }
  }

  /// Aborts a pending capture/release generation after gesture cancellation or identity loss.
  Future<void> abortDjScratchReleaseCapture() async {
    await _invokeAccepted('abortDjScratchReleaseCapture', const <String, Object>{});
  }

  /// Queries whether the configured Media3 PCM processor can render live
  /// platter control. Release-tail transfer is checked separately at gesture start.
  Future<bool> isDjScratchControlReady({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty) {
      throw ArgumentError.value(expectedMediaId, 'expectedMediaId', 'Must not be empty.');
    }
    return await _methodChannel.invokeMethod<bool>(
          'isDjScratchControlReady',
          <String, Object>{
            'deckId': deckId,
            'expectedMediaId': expectedMediaId,
          },
        ) ==
        true;
  }

  Future<bool> isDjScratchReleaseInFlight({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty) {
      throw ArgumentError.value(expectedMediaId, 'expectedMediaId', 'Must not be empty.');
    }
    return await _methodChannel.invokeMethod<bool>(
      'isDjScratchReleaseInFlight',
      <String, Object>{'deckId': deckId, 'expectedMediaId': expectedMediaId},
    ) == true;
  }

  Future<Duration?> getDjScratchCursor({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty) {
      throw ArgumentError.value(expectedMediaId, 'expectedMediaId', 'Must not be empty.');
    }
    final value = await _methodChannel.invokeMethod<int>(
      'getDjScratchCursorMediaTimeUs',
      <String, Object>{'deckId': deckId, 'expectedMediaId': expectedMediaId},
    );
    return value == null ? null : Duration(microseconds: value);
  }

  /// Publishes signed platter velocity to the native timestamped PCM renderer.
  /// Release candidates may enable this path for physical-device validation.
  Future<void> setDjScratchControl({
    required String deckId,
    required String expectedMediaId,
    required bool active,
    required double velocity,
    required Duration anchor,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty || !velocity.isFinite ||
        velocity.abs() > 4.0 || anchor.isNegative) {
      throw ArgumentError('Scratch control requires a track identity, finite velocity within ±4x and a nonnegative anchor.');
    }
    await _invokeAccepted('setDjScratchControl', <String, Object>{
      'deckId': deckId,
      'expectedMediaId': expectedMediaId,
      'active': active,
      'velocity': velocity,
      'anchorMediaTimeUs': anchor.inMicroseconds,
    });
  }

  Future<void> setDjDeckLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (start.isNegative || end <= start ||
        end - start < const Duration(milliseconds: 120) ||
        expectedMediaId.trim().isEmpty) {
      throw ArgumentError('A DJ loop requires ordered points at least 120 ms apart and a track identity.');
    }
    await _invokeAccepted('setDjDeckLoopRange', <String, Object>{
      'deckId': deckId,
      'startMs': start.inMilliseconds,
      'endMs': end.inMilliseconds,
      'expectedMediaId': expectedMediaId,
    });
  }

  Future<void> setAutomaticDjLoopRange({
    required String deckId,
    required Duration start,
    required Duration end,
    required Duration triggerAt,
    required int repeatCount,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (start.isNegative || end <= start ||
        end - start < const Duration(milliseconds: 120) ||
        triggerAt < start || triggerAt > end ||
        repeatCount < 1 || repeatCount > 2 ||
        expectedMediaId.trim().isEmpty) {
      throw ArgumentError('Automatic DJ loops require ordered points, an in-range trigger, one or two repeats and a track identity.');
    }
    await _invokeAccepted('setAutomaticDjLoopRange', <String, Object>{
      'deckId': deckId,
      'startMs': start.inMilliseconds,
      'endMs': end.inMilliseconds,
      'triggerAtMs': triggerAt.inMilliseconds,
      'repeatCount': repeatCount,
      'expectedMediaId': expectedMediaId,
    });
  }

  Future<void> clearDjDeckLoop({required String deckId}) async {
    _validatePhysicalDeck(deckId);
    await _invokeAccepted('clearDjDeckLoop', <String, Object>{'deckId': deckId});
  }

  Future<void> clearDjDeck(String deckId) async {
    _validatePhysicalDeck(deckId);
    await _invokeAccepted('clearDjDeck', <String, Object>{'deckId': deckId});
  }

  Future<void> setDjDeckPlaybackParameters({
    required String deckId,
    required double speed,
    required double pitch,
  }) async {
    _validatePhysicalDeck(deckId);
    for (final entry in <String, double>{'speed': speed, 'pitch': pitch}.entries) {
      if (!entry.value.isFinite || entry.value < 0.5 || entry.value > 2.0) {
        throw ArgumentError.value(
          entry.value,
          entry.key,
          'Must be finite and between 0.5 and 2.0.',
        );
      }
    }
    await _invokeAccepted('setDjDeckPlaybackParameters', <String, Object>{
      'deckId': deckId,
      'speed': speed,
      'pitch': pitch,
    });
  }

  Future<void> setDjDeckEq({
    required String deckId,
    required List<double> gainsDb,
  }) async {
    _validatePhysicalDeck(deckId);
    if (gainsDb.length != 3 ||
        gainsDb.any((gain) => !gain.isFinite || gain < -12.0 || gain > 12.0)) {
      throw ArgumentError('DJ EQ requires three finite gains from -12 to +12 dB.');
    }
    await _invokeAccepted('setDjDeckEq', <String, Object>{
      'deckId': deckId,
      'centersHz': const [80.0, 1000.0, 12000.0],
      'gainsDb': gainsDb,
    });
  }

  Future<void> clearDjDeckEq({required String deckId}) async {
    _validatePhysicalDeck(deckId);
    await _invokeAccepted('clearDjDeckEq', <String, Object>{'deckId': deckId});
  }

  Future<void> setDjDeckFilter({required String deckId, required int type, required double cutoffHz}) async {
    _validatePhysicalDeck(deckId);
    if (!const [0, 3, 4].contains(type) || !cutoffHz.isFinite || cutoffHz < 40 || cutoffHz > 18000) {
      throw ArgumentError('DJ filter requires bypass/low-pass/high-pass and cutoff from 40 to 18000 Hz.');
    }
    await _invokeAccepted('setDjDeckFilter', <String, Object>{'deckId': deckId, 'type': type, 'cutoffHz': cutoffHz});
  }

  Future<void> setAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
    required int mode,
    required double wet,
    required double feedback,
    required double delayMs,
    required double rateHz,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty || mode < 0 || mode > 3 ||
        !wet.isFinite || wet < 0 || wet > 0.7 ||
        !feedback.isFinite || feedback < 0 || feedback > 0.65 ||
        !delayMs.isFinite || delayMs < 40 || delayMs > 650 ||
        !rateHz.isFinite || rateHz < 0.05 || rateHz > 3) {
      throw ArgumentError('Automatic DJ FX requires an identity and bounded PCM effect parameters.');
    }
    await _invokeAccepted('setAutomaticDjFx', <String, Object>{
      'deckId': deckId,
      'expectedMediaId': expectedMediaId,
      'mode': mode,
      'wet': wet,
      'feedback': feedback,
      'delayMs': delayMs,
      'rateHz': rateHz,
    });
  }

  Future<void> clearAutomaticDjFx({
    required String deckId,
    required String expectedMediaId,
  }) async {
    _validatePhysicalDeck(deckId);
    if (expectedMediaId.trim().isEmpty) throw ArgumentError.value(expectedMediaId, 'expectedMediaId');
    await _invokeAccepted('clearAutomaticDjFx', <String, Object>{
      'deckId': deckId,
      'expectedMediaId': expectedMediaId,
    });
  }

  void _validatePhysicalDeck(String deckId) {
    if (deckId != 'A' && deckId != 'B') {
      throw ArgumentError.value(deckId, 'deckId', 'Must be A or B.');
    }
  }

  Future<void> setVolume(double volume) async {
    if (!volume.isFinite) {
      throw ArgumentError.value(volume, 'volume', 'Must be finite.');
    }
    await _invokeAccepted(
      'setVolume',
      <String, Object>{'value': volume.clamp(0.0, 1.0).toDouble()},
    );
  }

  /// Sets the non-crossfade output factors as one atomic gain-policy update.
  /// Track level, sleep fade and focus duck are normalized to [0, 1]. Preamp
  /// is a linear gain in [0, 4] so positive preamp can boost before output cap.
  Future<void> setGainFactors({
    double trackLevel = 1.0,
    double preamp = 1.0,
    double sleepFade = 1.0,
    double focusDuck = 1.0,
  }) async {
    final factors = <String, double>{
      'trackLevel': trackLevel,
      'preamp': preamp,
      'sleepFade': sleepFade,
      'focusDuck': focusDuck,
    };
    for (final entry in factors.entries) {
      final max = entry.key == 'preamp' ? 4.0 : 1.0;
      if (!entry.value.isFinite || entry.value < 0 || entry.value > max) {
        throw ArgumentError.value(
          entry.value,
          entry.key,
          entry.key == 'preamp'
              ? 'Must be finite and between 0 and 4.'
              : 'Must be finite and between 0 and 1.',
        );
      }
    }
    await _invokeAccepted('setGainFactors', factors);
  }

  Future<void> preloadNext(
    Media3QueueItem item, {
    List<Media3QueueItem>? queue,
    int startIndex = 0,
    Duration startPosition = Duration.zero,
  }) async {
    if (startPosition.isNegative) {
      throw ArgumentError.value(
        startPosition,
        'startPosition',
        'Must not be negative.',
      );
    }
    final items = queue ?? <Media3QueueItem>[item];
    if (items.isEmpty) {
      throw ArgumentError.value(items.length, 'queue', 'Queue must not be empty.');
    }
    if (startIndex < 0 || startIndex >= items.length) {
      throw ArgumentError.value(startIndex, 'startIndex', 'Must identify the incoming item.');
    }
    if (items[startIndex].id != item.id || items[startIndex].uri != item.uri) {
      throw ArgumentError('The selected queue occurrence must match the incoming item.');
    }
    await _invokeAccepted(
      'preloadNext',
      <String, Object?>{
        'item': item.toMap(),
        'items': items.map((entry) => entry.toMap()).toList(growable: false),
        'startIndex': startIndex,
        'positionMs': startPosition.inMilliseconds,
      },
    );
  }

  /// Repositions only the prepared standby deck. Native code verifies that
  /// the expected media identity is still loaded and no transition is running.
  Future<void> seekStandby({
    required Duration position,
    required String expectedMediaId,
    required int expectedQueueIndex,
  }) async {
    if (position.isNegative) {
      throw ArgumentError.value(position, 'position', 'Must not be negative.');
    }
    if (expectedMediaId.trim().isEmpty) {
      throw ArgumentError.value(expectedMediaId, 'expectedMediaId', 'Must not be empty.');
    }
    if (expectedQueueIndex < 0) {
      throw ArgumentError.value(expectedQueueIndex, 'expectedQueueIndex', 'Must not be negative.');
    }
    await _invokeAccepted(
      'seekStandby',
      <String, Object>{
        'positionMs': position.inMilliseconds,
        'expectedMediaId': expectedMediaId,
        'expectedQueueIndex': expectedQueueIndex,
      },
    );
  }

  Future<void> crossfade({Duration duration = const Duration(seconds: 5)}) async {
    if (duration < const Duration(milliseconds: 250) ||
        duration > const Duration(seconds: 15)) {
      throw ArgumentError.value(duration, 'duration', 'Must be between 250 ms and 15 s.');
    }
    await _invokeAccepted(
      'crossfade',
      <String, Object>{'durationMs': duration.inMilliseconds},
    );
  }

  Future<void> cancelCrossfade() => _command('cancelCrossfade');

  Future<void> setCrossfadeCurve(String curve) async {
    const supported = {'linear', 'equal_power', 'ease_in', 'ease_out', 'ease_in_out'};
    if (!supported.contains(curve)) {
      throw ArgumentError.value(curve, 'curve', 'Unsupported crossfade curve.');
    }
    await _invokeAccepted('setCrossfadeCurve', <String, Object>{'curve': curve});
  }

  Future<Map<Object?, Object?>> getCrossfadeState() async {
    final state = await _methodChannel.invokeMapMethod<Object?, Object?>('crossfadeState');
    return state ?? <Object?, Object?>{'status': 'unknown'};
  }

  Future<Media3PlaybackState> getState() async {
    final value = await _methodChannel.invokeMapMethod<Object?, Object?>('getState');
    if (value == null) {
      throw StateError('Native Media3 bridge returned no playback state.');
    }
    return Media3PlaybackState.fromMap(value);
  }

  Future<void> _command(String method) async {
    await _invokeAccepted(method);
  }

  /// Native commands acknowledge acceptance with true. Treat false or a
  /// missing acknowledgement as failure so the Dart runtime cannot commit
  /// state for a queue/transport operation the native service rejected.
  Future<void> _invokeAccepted(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final accepted = await _methodChannel.invokeMethod<bool>(method, arguments);
    if (accepted != true) {
      throw PlatformException(
        code: 'MEDIA3_COMMAND_REJECTED',
        message: 'Native Media3 did not accept "$method".',
      );
    }
  }
}


/// Queue descriptor sent to the native Media3 session.
class Media3QueueItem {
  const Media3QueueItem({
    required this.id,
    required this.uri,
    required this.title,
    this.artist,
    this.album,
    this.artworkUri,
  });

  final String id;
  final Uri uri;
  final String title;
  final String? artist;
  final String? album;
  final Uri? artworkUri;

  factory Media3QueueItem.fromSong(Song song) {
    final rawPath = song.filePath.trim();
    if (rawPath.isEmpty) {
      throw ArgumentError.value(song.filePath, 'song.filePath', 'Media path must not be empty.');
    }
    Uri asUri(String value) {
      final parsed = Uri.tryParse(value);
      if (parsed != null && parsed.hasScheme) return parsed;
      return Uri.file(value);
    }

    final art = song.albumArt?.trim() ?? '';
    return Media3QueueItem(
      id: song.id,
      uri: asUri(rawPath),
      title: song.title,
      artist: song.artist,
      album: song.album,
      artworkUri: art.isEmpty ? null : asUri(art),
    );
  }

  Map<String, Object?> toMap() {
    if (id.trim().isEmpty) {
      throw ArgumentError.value(id, 'id', 'Queue item ID must not be empty.');
    }
    if (!uri.hasScheme) {
      throw ArgumentError.value(uri, 'uri', 'A URI with a scheme is required.');
    }
    if (artworkUri != null && !artworkUri!.hasScheme) {
      throw ArgumentError.value(artworkUri, 'artworkUri', 'Artwork URI must have a scheme.');
    }
    return <String, Object?>{
      'id': id,
      'uri': uri.toString(),
      'title': title,
      if (artist != null) 'artist': artist!,
      if (album != null) 'album': album!,
      if (artworkUri != null) 'artworkUri': artworkUri.toString(),
    };
  }
}
