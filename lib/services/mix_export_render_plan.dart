import 'dart:convert';

import 'package:flutter/services.dart';

import 'mix_export_manifest.dart';
import 'mix_export_timeline.dart';

/// Serializable, frame-accurate contract sent to Android's offline renderer.
class MixExportRenderPlan {
  MixExportRenderPlan._(this._value);

  final Map<String, Object?> _value;

  static const Map<String, String> _approvedSfxAssets = {
    'whoosh': 'assets/sfx/whoosh.wav',
    'impact': 'assets/sfx/impact.wav',
    'rewind': 'assets/sfx/rewind.wav',
    'vinylScratch': 'assets/sfx/vinyl_scratch.wav',
  };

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
      if (sfxSteps.length > 1) {
        throw const FormatException('Transition has multiple SFX instructions.');
      }
      final sfxStep = window.fallback || sfxSteps.isEmpty ? null : sfxSteps.single;
      final sfxParameters = sfxStep?.parameters;
      final sfxAssetId = sfxParameters?['assetId'];
      final sfxAssetPath = sfxParameters?['assetPath'];
      final sfxGain = sfxParameters?['gain'];
      final sfxOutputFrame = sfxStep == null
          ? null
          : window.outputStartFrame + _frames(sfxStep.atMs, manifest.sampleRate);
      if (sfxStep != null &&
          (sfxStep.atMs <= 0 ||
              sfxParameters?['kind'] != manifestTransition.kind ||
              sfxParameters?['snapped'] != true ||
              sfxAssetId is! String ||
              sfxAssetPath is! String ||
              _approvedSfxAssets[sfxAssetId] != sfxAssetPath ||
              sfxGain is! num || !sfxGain.isFinite ||
              sfxGain <= 0 || sfxGain > 0.12 ||
              sfxOutputFrame == null ||
              sfxOutputFrame <= window.outputStartFrame ||
              sfxOutputFrame >= window.outputEndFrame)) {
        throw const FormatException('Transition has an invalid SFX instruction.');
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
        if (sfxStep != null) 'sfxAssetId': sfxAssetId,
        if (sfxStep != null) 'sfxAssetPath': sfxAssetPath,
        if (sfxStep != null) 'sfxOutputFrame': sfxOutputFrame,
        if (sfxStep != null) 'sfxGain': sfxGain,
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

