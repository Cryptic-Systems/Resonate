import 'dart:convert';

import 'package:flutter/services.dart';

import '../data/dj_sfx_asset_paths.g.dart';
import 'mix_execution_plan.dart';
import 'mix_export_manifest.dart';
import 'mix_export_timeline.dart';

/// Serializable, frame-accurate contract sent to Android's offline renderer.
class MixExportRenderPlan {
  MixExportRenderPlan._(this._value);

  final Map<String, Object?> _value;

  int get sampleRate => _value['sampleRate']! as int;
  int get totalFrames => _value['totalFrames']! as int;

  factory MixExportRenderPlan.fromTimeline({
    required MixExportManifest manifest,
    required MixExportTimeline timeline,
  }) {
    manifest.validate();
    if (timeline.sampleRate != manifest.sampleRate ||
        timeline.tracks.length != manifest.tracks.length ||
        timeline.transitions.length != manifest.tracks.length - 1 ||
        timeline.totalFrames <= 0) {
      throw const FormatException('Manifest and render timeline do not agree.');
    }

    final tracks = <Map<String, Object?>>[];
    for (var index = 0; index < manifest.tracks.length; index++) {
      final source = manifest.tracks[index];
      final placement = timeline.tracks[index];
      if (source.songId != placement.songId) {
        throw const FormatException('Timeline track order differs from the export manifest.');
      }
      tracks.add({
        'songId': source.songId,
        'sourceUri': source.sourceUri,
        'durationFrames': _frames(source.durationMs, manifest.sampleRate),
        'outputStartFrame': placement.outputStartFrame,
        'sourceStartFrame': placement.sourceStartFrame,
        'sourceEndFrame': placement.sourceEndFrame,
      });
    }

    final transitions = <Map<String, Object?>>[];
    var totalSfxCueCount = 0;
    for (var index = 0; index < timeline.transitions.length; index++) {
      final window = timeline.transitions[index];
      final outgoing = timeline.tracks[index];
      final incoming = timeline.tracks[index + 1];
      final manifestTransition = manifest.transitions[index];
      if (window.outgoingSongId != manifestTransition.outgoingSongId ||
          window.incomingSongId != manifestTransition.incomingSongId) {
        throw const FormatException('Timeline transition order differs from the export manifest.');
      }
      final bassDuckSteps = manifestTransition.steps
          .where((step) => step.action == 'duck_incoming_bass')
          .toList(growable: false);
      if (bassDuckSteps.length > 1) {
        throw const FormatException('Transition has multiple incoming bass-duck instructions.');
      }
      final bassDuck = window.fallback || bassDuckSteps.isEmpty ? null : bassDuckSteps.single;
      final bassDuckAmount = bassDuck?.parameters['amount'];
      final bassDuckDurationMs = bassDuck?.parameters['durationMs'];
      if (bassDuck != null &&
          (bassDuck.atMs != 0 || bassDuckAmount is! num ||
              !bassDuckAmount.isFinite || bassDuckAmount <= 0 || bassDuckAmount > 1 ||
              bassDuckDurationMs is! int || bassDuckDurationMs <= 0)) {
        throw const FormatException('Transition has an invalid incoming bass-duck instruction.');
      }
      final bassDuckDurationFrames = bassDuckDurationMs is int
          ? (bassDuckDurationMs * manifest.sampleRate / 1000).round()
          : null;
      if (bassDuckDurationFrames != null && bassDuckDurationFrames > window.durationFrames) {
        throw const FormatException('Incoming bass duck exceeds the rendered transition window.');
      }
      final sfxSteps = manifestTransition.steps
              .where((step) => step.action == 'trigger_sfx')
              .toList(growable: false);
      if (sfxSteps.length > 4) {
        throw const FormatException('Transition exceeds the four-cue SFX limit.');
      }
      final sfxCues = <Map<String, Object?>>[];
      for (final sfxStep in sfxSteps) {
        final parameters = sfxStep.parameters;
        final assetId = parameters['assetId'];
        final assetPath = parameters['assetPath'];
        final gain = parameters['gain'];
        final fadeInMs = parameters['fadeInMs'] ?? 0;
        final fadeOutMs = parameters['fadeOutMs'] ?? 0;
        final assetDurationMs =
            assetId is String ? djSfxAssetDurationsMs[assetId] : null;
        final outputFrame =
            window.outputStartFrame + _frames(sfxStep.atMs, manifest.sampleRate);
        if (sfxStep.atMs < 0 ||
            parameters['kind'] != manifestTransition.kind ||
            parameters['snapped'] != true ||
            assetId is! String ||
            assetPath is! String ||
            djSfxAssetPaths[assetId] != assetPath ||
            gain is! num || !gain.isFinite ||
            gain <= 0 || gain > 0.12 ||
            fadeInMs is! int || fadeOutMs is! int ||
            fadeInMs < 0 || fadeOutMs < 0 ||
            assetDurationMs == null ||
            fadeInMs + fadeOutMs > assetDurationMs ||
            outputFrame < window.outputStartFrame ||
            outputFrame >= window.outputEndFrame) {
          throw const FormatException('Transition has an invalid SFX instruction.');
        }
        sfxCues.add({
          'assetId': assetId,
          'assetPath': assetPath,
          'outputFrame': outputFrame,
          'gain': gain,
          'fadeInMs': fadeInMs,
          'fadeOutMs': fadeOutMs,
        });
      }
      totalSfxCueCount += sfxCues.length;
      if (totalSfxCueCount > 32) {
        throw const FormatException('Mix exceeds the 32-cue SFX limit.');
      }
      transitions.add({
        'outgoingSongId': window.outgoingSongId,
        'incomingSongId': window.incomingSongId,
        'outputStartFrame': window.outputStartFrame,
        'durationFrames': window.durationFrames,
        'outgoingSourceStartFrame':
            outgoing.sourceStartFrame + window.outputStartFrame - outgoing.outputStartFrame,
        'incomingSourceStartFrame': incoming.sourceStartFrame,
        if (bassDuck != null) 'bassDuckAmount': bassDuckAmount,
        if (bassDuckDurationFrames != null) 'bassDuckDurationFrames': bassDuckDurationFrames,
        if (sfxCues.isNotEmpty) 'sfxCues': List.unmodifiable(sfxCues),
      });
    }

    return MixExportRenderPlan._(Map.unmodifiable({
      'sampleRate': timeline.sampleRate,
      'totalFrames': timeline.totalFrames,
      // Keep the enqueue-time DSP snapshot inside the immutable native job.
      'dspSettings': manifest.dspSettings,
      'tracks': List.unmodifiable(tracks.map((item) => Map<String, Object?>.unmodifiable(item))),
      'transitions': List.unmodifiable(
        transitions.map((item) => Map<String, Object?>.unmodifiable(item)),
      ),
    }));
  }

  /// Compiles a saved-project execution snapshot directly into the native
  /// renderer contract. Occurrence IDs are used as native track identities so
  /// the same library song may appear more than once in one mix.
  factory MixExportRenderPlan.fromExecutionPlan({
    required MixExecutionPlan executionPlan,
    required Map<String, String> sourceUrisBySongId,
    required Map<String, Object?> dspSettings,
  }) {
    if (!executionPlan.canRender || executionPlan.tracks.length < 2 ||
        executionPlan.tracks.length > 500 ||
        executionPlan.transitions.length != executionPlan.tracks.length - 1) {
      throw const FormatException('The saved mix execution plan is not renderable.');
    }
    if (!const {32000, 44100, 48000}.contains(executionPlan.sampleRate) ||
        executionPlan.channels != 2 ||
        !const {128, 192, 256, 320}.contains(executionPlan.bitrateKbps)) {
      throw const FormatException('The saved mix has an unsupported export configuration.');
    }
    jsonEncode(dspSettings);
    if (executionPlan.automation.isNotEmpty) {
      throw const FormatException(
        'This project contains automation lanes that the offline project renderer does not support yet.',
      );
    }
    final settings = executionPlan.settings;
    final targetDurationMs = settings['targetDurationMs'];
    if (targetDurationMs is int &&
        (executionPlan.totalDurationMs - targetDurationMs).abs() > 1000) {
      throw const FormatException(
        'The mix does not meet its target duration; the offline project renderer cannot trim or time-stretch tracks to reach it.',
      );
    }
    if (settings['beatMatch'] == true ||
        settings['phraseAlign'] == true ||
        settings['normalize'] == true ||
        settings['energyProgression'] != 'preserve' ||
        (settings['peakCeilingDb'] is num &&
            (settings['peakCeilingDb'] as num).toDouble() != -1.0)) {
      throw const FormatException(
        'The project uses mix-wide processing settings that the offline project renderer does not support yet.',
      );
    }

    final tracksByOccurrence = <String, MixExecutionTrack>{};
    final nativeTracks = <Map<String, Object?>>[];
    for (var index = 0; index < executionPlan.tracks.length; index++) {
      final track = executionPlan.tracks[index];
      if (track.gainDb.abs() > 0.000001) {
        throw FormatException(
          'Track "${track.title}" has a gain adjustment, which the offline project renderer does not support yet.',
        );
      }
      if (!track.playbackRate.isFinite || (track.playbackRate - 1).abs() > 0.000001) {
        throw FormatException(
          'Track "${track.title}" uses playback-rate adjustment, which the offline project renderer does not support yet.',
        );
      }
      if (track.sourceFingerprint != null) {
        throw FormatException(
          'Track "${track.title}" has a stored source fingerprint that cannot be verified against the current library record yet.',
        );
      }
      final sourceUri = sourceUrisBySongId[track.songId]?.trim();
      if (sourceUri == null || sourceUri.isEmpty) {
        throw FormatException(
          'The library source for "${track.title}" is missing. Locate or replace the track before exporting.',
        );
      }
      final parsedUri = Uri.tryParse(sourceUri);
      final normalizedUri = parsedUri?.hasScheme == true
          ? sourceUri
          : sourceUri.startsWith('/')
              ? Uri.file(sourceUri).toString()
              : '';
      final scheme = Uri.tryParse(normalizedUri)?.scheme.toLowerCase();
      if (!const {'content', 'file', 'android.resource'}.contains(scheme)) {
        throw FormatException(
          'The source for "${track.title}" does not have a supported local audio URI.',
        );
      }
      final sourceStartFrame = _frames(track.sourceStartMs, executionPlan.sampleRate);
      final sourceEndFrame = _frames(track.sourceEndMs, executionPlan.sampleRate);
      final outputStartFrame = _frames(track.outputStartMs, executionPlan.sampleRate);
      if (track.sourceStartMs < 0 ||
          track.sourceEndMs <= track.sourceStartMs ||
          track.outputStartMs < 0 ||
          (index == 0 && outputStartFrame != 0)) {
        throw FormatException('Track "${track.title}" has an unsupported source window.');
      }
      tracksByOccurrence[track.occurrenceId] = track;
      nativeTracks.add({
        'songId': track.occurrenceId,
        'sourceUri': normalizedUri,
        'durationFrames': sourceEndFrame,
        'outputStartFrame': outputStartFrame,
        'sourceStartFrame': sourceStartFrame,
        'sourceEndFrame': sourceEndFrame,
      });
    }

    final nativeTransitions = <Map<String, Object?>>[];
    var totalSfxCueCount = 0;
    for (var index = 0; index < executionPlan.transitions.length; index++) {
      final transition = executionPlan.transitions[index];
      final outgoing = tracksByOccurrence[transition.outgoingOccurrenceId];
      final incoming = tracksByOccurrence[transition.incomingOccurrenceId];
      if (transition.kind.name != 'safeCrossfade' && !transition.fallback) {
        throw FormatException(
          'Transition "${transition.id}" uses ${transition.kind.name}, which the offline project renderer does not support yet.',
        );
      }
      if (transition.overrides.isNotEmpty) {
        throw FormatException(
          'Transition "${transition.id}" has overrides that the offline project renderer does not support yet.',
        );
      }
      if (outgoing == null || incoming == null ||
          transition.durationMs <= 0 ||
          transition.startMs < outgoing.outputStartMs ||
          incoming.outputStartMs != transition.startMs) {
        throw FormatException('Transition "${transition.id}" does not align with its track placements.');
      }
      final outputStartFrame = _frames(transition.startMs, executionPlan.sampleRate);
      final outgoingSourceStartFrame =
          _frames(outgoing.sourceStartMs, executionPlan.sampleRate) +
          outputStartFrame -
          _frames(outgoing.outputStartMs, executionPlan.sampleRate);
      final incomingSourceStartFrame = _frames(
        incoming.sourceStartMs,
        executionPlan.sampleRate,
      );
      final durationFrames = _frames(transition.durationMs, executionPlan.sampleRate);
      final outgoingSourceEndFrame = _frames(outgoing.sourceEndMs, executionPlan.sampleRate);
      final incomingSourceEndFrame = _frames(incoming.sourceEndMs, executionPlan.sampleRate);
      if (outgoingSourceStartFrame < _frames(outgoing.sourceStartMs, executionPlan.sampleRate) ||
          outgoingSourceStartFrame > outgoingSourceEndFrame ||
          durationFrames > outgoingSourceEndFrame - outgoingSourceStartFrame ||
          durationFrames > incomingSourceEndFrame - incomingSourceStartFrame) {
        throw FormatException('Transition "${transition.id}" exceeds its prepared source windows.');
      }

      final sfxCues = <Map<String, Object?>>[];
      for (final cue in transition.sfxCues.where((cue) => cue.enabled)) {
        final assetPath = djSfxAssetPaths[cue.assetId];
        final cueOutputFrame = outputStartFrame + _frames(cue.offsetMs, executionPlan.sampleRate);
        final assetDurationMs = djSfxAssetDurationsMs[cue.assetId];
        if (assetPath == null ||
            assetDurationMs == null ||
            cue.offsetMs < 0 ||
            cue.offsetMs >= transition.durationMs ||
            !cue.gain.isFinite ||
            cue.gain <= 0 ||
            cue.gain > 0.12 ||
            cue.fadeInMs < 0 ||
            cue.fadeOutMs < 0 ||
            cue.fadeInMs + cue.fadeOutMs > assetDurationMs ||
            cueOutputFrame < outputStartFrame ||
            cueOutputFrame >= outputStartFrame + durationFrames) {
          throw FormatException('Transition "${transition.id}" contains an invalid SFX cue.');
        }
        sfxCues.add({
          'assetId': cue.assetId,
          'assetPath': assetPath,
          'outputFrame': cueOutputFrame,
          'gain': cue.gain,
          'fadeInMs': cue.fadeInMs,
          'fadeOutMs': cue.fadeOutMs,
        });
      }
      if (transition.sfxCues.length > 4) {
        throw FormatException('Transition "${transition.id}" exceeds the four-cue limit.');
      }
      totalSfxCueCount += sfxCues.length;
      if (totalSfxCueCount > 32) {
        throw const FormatException('Mix exceeds the 32-cue SFX limit.');
      }

      final rawCrossfadeCurve =
          transition.overrides['crossfadeCurve'] ?? settings['crossfadeCurve'] ?? 'equal_power';
      if (rawCrossfadeCurve is! String ||
          !const {'linear', 'equal_power', 'ease_in', 'ease_out', 'ease_in_out'}
              .contains(rawCrossfadeCurve)) {
        throw FormatException(
          'Transition "${transition.id}" has an unsupported crossfade curve.',
        );
      }
      nativeTransitions.add({
        'outgoingSongId': transition.outgoingOccurrenceId,
        'incomingSongId': transition.incomingOccurrenceId,
        'outputStartFrame': outputStartFrame,
        'durationFrames': durationFrames,
        'outgoingSourceStartFrame': outgoingSourceStartFrame,
        'incomingSourceStartFrame': incomingSourceStartFrame,
        'crossfadeCurve': rawCrossfadeCurve,
        if (sfxCues.isNotEmpty) 'sfxCues': List.unmodifiable(sfxCues),
      });
    }

    final last = executionPlan.tracks.last;
    final totalFrames =
        _frames(last.outputStartMs, executionPlan.sampleRate) +
        _frames(last.sourceEndMs, executionPlan.sampleRate) -
        _frames(last.sourceStartMs, executionPlan.sampleRate);
    if (totalFrames <= 0) {
      throw const FormatException('The saved mix has no renderable output duration.');
    }
    return MixExportRenderPlan._(Map.unmodifiable({
      'projectId': executionPlan.projectId,
      'projectRevision': executionPlan.projectRevision,
      'rendererVersion': executionPlan.rendererVersion,
      'sampleRate': executionPlan.sampleRate,
      'totalFrames': totalFrames,
      'dspSettings': Map<String, Object?>.unmodifiable(dspSettings),
      'tracks': List.unmodifiable(
        nativeTracks.map((item) => Map<String, Object?>.unmodifiable(item)),
      ),
      'transitions': List.unmodifiable(
        nativeTransitions.map((item) => Map<String, Object?>.unmodifiable(item)),
      ),
    }));
  }

  Map<String, Object?> toMap() => _value;

  String toJson() => jsonEncode(_value);

  static int _frames(int milliseconds, int sampleRate) =>
      (milliseconds * sampleRate / 1000).round();
}


/// User-facing ID3 metadata captured with the immutable export job.
class MixExportMetadata {
  const MixExportMetadata({
    required this.title,
    required this.artists,
    required this.album,
    required this.trackListing,
    this.encoder = 'Resonate',
  });

  final String title;
  final List<String> artists;
  final String album;
  final List<String> trackListing;
  final String encoder;

  Map<String, Object?> toMap() => {
    'title': title,
    'artists': List<String>.unmodifiable(artists),
    'album': album,
    'trackListing': List<String>.unmodifiable(trackListing),
    'encoder': encoder,
  };
}

/// Durable native WorkManager job state.
class MixExportJobStatus {
  const MixExportJobStatus({
    this.jobId = '',
    this.displayName,
    this.createdAtEpochMs = 0,
    required this.status,
    required this.renderedFrames,
    required this.totalFrames,
    this.detail,
    this.outputUri,
  });

  final String jobId;
  final String? displayName;
  final int createdAtEpochMs;
  final String status;
  final int renderedFrames;
  final int totalFrames;
  final String? detail;
  final String? outputUri;

  double get progress => totalFrames <= 0
      ? 0
      : (renderedFrames / totalFrames).clamp(0.0, 1.0);
}

/// Thin platform bridge. Native validation runs off the Android UI thread.
class MixExportRenderPlanBridge {
  MixExportRenderPlanBridge._();

  static const MethodChannel _channel =
      MethodChannel('com.aetherion.resonate/media_store');

  static Future<Map<String, Object?>> validate(MixExportRenderPlan plan) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'validateOfflineMixRenderPlan',
      {'planJson': plan.toJson()},
    );
    if (result == null || result['valid'] != true) {
      throw PlatformException(
        code: 'INVALID_OFFLINE_MIX_RENDER_PLAN',
        message: 'Native renderer did not confirm the render plan.',
      );
    }
    return result.map((key, value) => MapEntry(key.toString(), value));
  }

  static Future<String> enqueue({
    required MixExportRenderPlan plan,
    required MixExportMetadata metadata,
    required int bitrateKbps,
    required String displayName,
  }) async {
    await validate(plan);
    if (displayName.trim().isEmpty || !displayName.toLowerCase().endsWith('.mp3')) {
      throw ArgumentError.value(displayName, 'displayName', 'A non-empty .mp3 filename is required.');
    }
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'enqueueOfflineMixExport',
      {
        'planJson': plan.toJson(),
        'metadata': metadata.toMap(),
        'bitrateKbps': bitrateKbps,
        'displayName': displayName,
      },
    );
    final jobId = result?['jobId'];
    if (jobId is! String || jobId.isEmpty) {
      throw PlatformException(
        code: 'OFFLINE_MIX_EXPORT_ENQUEUE_FAILED',
        message: 'Android did not return an export job identifier.',
      );
    }
    return jobId;
  }

  static Future<void> cancel(String jobId) async {
    if (jobId.trim().isEmpty) throw ArgumentError.value(jobId, 'jobId');
    await _channel.invokeMethod<bool>(
      'cancelOfflineMixExport',
      {'jobId': jobId},
    );
  }

  static Future<List<MixExportJobStatus>> listStatuses() async {
    final rows = await _channel.invokeListMethod<Object?>('listOfflineMixExports');
    return (rows ?? const <Object?>[]).whereType<Map>().map((row) {
      final value = row.map((key, item) => MapEntry(key.toString(), item));
      return MixExportJobStatus(
        jobId: value['jobId'] as String? ?? '',
        displayName: value['displayName'] as String?,
        createdAtEpochMs: (value['createdAtEpochMs'] as num?)?.toInt() ?? 0,
        status: value['status'] as String? ?? 'unknown',
        renderedFrames: (value['renderedFrames'] as num?)?.toInt() ?? 0,
        totalFrames: (value['totalFrames'] as num?)?.toInt() ?? 0,
        detail: value['detail'] as String?,
        outputUri: value['outputUri'] as String?,
      );
    }).toList(growable: false);
  }

  static Future<MixExportJobStatus?> status(String jobId) async {
    if (jobId.trim().isEmpty) throw ArgumentError.value(jobId, 'jobId');
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'getOfflineMixExportStatus',
      {'jobId': jobId},
    );
    if (result == null) return null;
    return MixExportJobStatus(
      status: result['status'] as String? ?? 'unknown',
      renderedFrames: (result['renderedFrames'] as num?)?.toInt() ?? 0,
      totalFrames: (result['totalFrames'] as num?)?.toInt() ?? 0,
      detail: result['detail'] as String?,
      outputUri: result['outputUri'] as String?,
    );
  }
}

