import 'dart:convert';

import 'package:flutter/services.dart';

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
    for (var index = 0; index < timeline.transitions.length; index++) {
      final window = timeline.transitions[index];
      final outgoing = timeline.tracks[index];
      final incoming = timeline.tracks[index + 1];
      final manifestTransition = manifest.transitions[index];
      if (window.outgoingSongId != manifestTransition.outgoingSongId ||
          window.incomingSongId != manifestTransition.incomingSongId) {
        throw const FormatException('Timeline transition order differs from the export manifest.');
      }
      transitions.add({
        'outgoingSongId': window.outgoingSongId,
        'incomingSongId': window.incomingSongId,
        'outputStartFrame': window.outputStartFrame,
        'durationFrames': window.durationFrames,
        'outgoingSourceStartFrame':
            outgoing.sourceStartFrame + window.outputStartFrame - outgoing.outputStartFrame,
        'incomingSourceStartFrame': incoming.sourceStartFrame,
      });
    }

    return MixExportRenderPlan._(Map.unmodifiable({
      'sampleRate': timeline.sampleRate,
      'totalFrames': timeline.totalFrames,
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
      throw const PlatformException(
        code: 'INVALID_OFFLINE_MIX_RENDER_PLAN',
        message: 'Native renderer did not confirm the render plan.',
      );
    }
    return result.map((key, value) => MapEntry(key.toString(), value));
  }
}
