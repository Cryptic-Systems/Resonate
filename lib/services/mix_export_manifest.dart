import 'dart:convert';

import '../dj_engine/core/dj_types.dart';
import 'dj_session_coordinator.dart';

/// Immutable, versioned contract between DJ mix planning and offline rendering.
///
/// The renderer must consume this snapshot only; it must not read mutable
/// player state, the current playlist, or live DSP preferences mid-export.
class MixExportManifest {
  MixExportManifest._({
    required this.schemaVersion,
    required this.mixRevision,
    required this.scope,
    required this.scopeId,
    required this.createdAtUtc,
    required this.sampleRate,
    required this.channels,
    required this.bitrateKbps,
    required this.tracks,
    required this.transitions,
    required this.dspSettings,
  });

  static const int currentSchemaVersion = 1;
  static const int defaultSampleRate = 44100;
  static const int defaultChannels = 2;
  static const int defaultBitrateKbps = 320;

  final int schemaVersion;
  final int mixRevision;
  final String scope;
  final String? scopeId;
  final String createdAtUtc;
  final int sampleRate;
  final int channels;
  final int bitrateKbps;
  final List<MixExportTrack> tracks;
  final List<MixExportTransition> transitions;
  final Map<String, Object?> dspSettings;

  factory MixExportManifest.fromSuggestion({
    required DjSuggestionMix mix,
    required Map<String, Object?> dspSettings,
    DateTime? createdAt,
    int sampleRate = defaultSampleRate,
    int channels = defaultChannels,
    int bitrateKbps = defaultBitrateKbps,
  }) {
    final tracks = mix.orderedSongs.map((song) => MixExportTrack(
      songId: song.id,
      title: song.title,
      artist: song.artist,
      album: song.album,
      sourceUri: song.filePath,
      durationMs: song.duration.inMilliseconds,
    )).toList(growable: false);
    final transitions = mix.transitions.map((transition) {
      final plan = transition.plan;
      return MixExportTransition(
        outgoingSongId: transition.outgoingSongId,
        incomingSongId: transition.incomingSongId,
        kind: plan.candidate.kind.name,
        outgoingStartMs: plan.candidate.outgoingStartMs,
        incomingStartMs: plan.candidate.incomingStartMs,
        durationMs: _effectiveDurationMs(
          candidateDurationMs: plan.candidate.durationMs,
          steps: plan.steps,
        ),
        confidence: plan.candidate.confidence,
        fallback: plan.fallback,
        fallbackReason: plan.reason,
        steps: plan.steps.map((step) => MixExportStep(
          action: step.action,
          atMs: step.atMs,
          parameters: _freezeMap(Map<String, Object?>.from(step.parameters)),
        )).toList(growable: false),
      );
    }).toList(growable: false);
    final manifest = MixExportManifest._(
      schemaVersion: currentSchemaVersion,
      mixRevision: mix.revision,
      scope: mix.scope.name,
      scopeId: mix.scopeId,
      createdAtUtc: (createdAt ?? DateTime.now()).toUtc().toIso8601String(),
      sampleRate: sampleRate,
      channels: channels,
      bitrateKbps: bitrateKbps,
      tracks: tracks,
      transitions: transitions,
      dspSettings: _freezeMap(dspSettings),
    );
    manifest.validate();
    return manifest;
  }

  static int _effectiveDurationMs({
    required int candidateDurationMs,
    required List<DjExecutionStep> steps,
  }) {
    final extensions = steps.where((step) => step.action == 'extend_crossfade');
    if (extensions.isEmpty) return candidateDurationMs;
    if (extensions.length != 1) {
      throw const FormatException('Transition has multiple crossfade duration overrides.');
    }
    final step = extensions.single;
    final duration = step.parameters['durationMs'];
    if (step.atMs != 0 || duration is! int || duration < candidateDurationMs) {
      throw const FormatException('Transition has an invalid extended crossfade duration.');
    }
    return duration;
  }

  factory MixExportManifest.fromJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) throw const FormatException('Mix export manifest must be an object.');
    final map = Map<String, dynamic>.from(decoded);
    final rawTracks = map['tracks'];
    final rawTransitions = map['transitions'];
    final rawDsp = map['dspSettings'];
    if (rawTracks is! List || rawTransitions is! List || rawDsp is! Map) {
      throw const FormatException('Mix export manifest is missing required collections.');
    }
    final manifest = MixExportManifest._(
      schemaVersion: _integer(map['schemaVersion'], 'schemaVersion'),
      mixRevision: _integer(map['mixRevision'], 'mixRevision'),
      scope: _string(map['scope'], 'scope'),
      scopeId: map['scopeId'] as String?,
      createdAtUtc: _string(map['createdAtUtc'], 'createdAtUtc'),
      sampleRate: _integer(map['sampleRate'], 'sampleRate'),
      channels: _integer(map['channels'], 'channels'),
      bitrateKbps: _integer(map['bitrateKbps'], 'bitrateKbps'),
      tracks: rawTracks.map((value) => MixExportTrack.fromJson(value)).toList(growable: false),
      transitions: rawTransitions.map((value) => MixExportTransition.fromJson(value)).toList(growable: false),
      dspSettings: _freezeMap(Map<String, Object?>.from(rawDsp)),
    );
    manifest.validate();
    return manifest;
  }

  String toJson() => jsonEncode({
    'schemaVersion': schemaVersion,
    'mixRevision': mixRevision,
    'scope': scope,
    'scopeId': scopeId,
    'createdAtUtc': createdAtUtc,
    'sampleRate': sampleRate,
    'channels': channels,
    'bitrateKbps': bitrateKbps,
    'tracks': tracks.map((track) => track.toJson()).toList(),
    'transitions': transitions.map((transition) => transition.toJson()).toList(),
    'dspSettings': dspSettings,
  });

  void validate() {
    if (schemaVersion != currentSchemaVersion) {
      throw FormatException('Unsupported mix export schema: $schemaVersion.');
    }
    final createdAt = DateTime.tryParse(createdAtUtc);
    if (mixRevision < 1 || createdAt == null || !createdAt.isUtc) {
      throw const FormatException('Invalid mix revision or creation timestamp.');
    }
    if (!const {32000, 44100, 48000}.contains(sampleRate) || channels != 2 ||
        !const {128, 192, 256, 320}.contains(bitrateKbps)) {
      throw const FormatException('Unsupported MP3 render configuration.');
    }
    if (tracks.length < 2 || tracks.length > 500) {
      throw const FormatException('An export mix must contain between 2 and 500 tracks.');
    }
    final ids = tracks.map((track) => track.songId).toList();
    if (ids.any((id) => id.trim().isEmpty) || ids.toSet().length != ids.length) {
      throw const FormatException('Track IDs must be unique and non-empty.');
    }
    for (final track in tracks) {
      if (track.sourceUri.trim().isEmpty || track.durationMs <= 0) {
        throw FormatException('Track ${track.songId} has no valid source or duration.');
      }
    }
    if (transitions.length != tracks.length - 1) {
      throw const FormatException('There must be exactly one transition between adjacent tracks.');
    }
    for (var i = 0; i < transitions.length; i++) {
      final transition = transitions[i];
      if (transition.outgoingSongId != ids[i] || transition.incomingSongId != ids[i + 1]) {
        throw const FormatException('Transition order does not match the reviewed track order.');
      }
      if (!const {'outroIntro', 'phraseBlend', 'breakdownDrop', 'beatBlend', 'energyBridge', 'safeCrossfade'}.contains(transition.kind) ||
          transition.durationMs < 0 || transition.outgoingStartMs < 0 ||
          transition.incomingStartMs < 0 || !transition.confidence.isFinite ||
          transition.confidence < 0 || transition.confidence > 1) {
        throw const FormatException('Transition contains invalid timing or confidence.');
      }
      if (!transition.fallback && transition.steps.isEmpty) {
        throw const FormatException('A non-fallback transition requires an execution timeline.');
      }
    }
    // Ensure settings can be persisted and reconstructed without runtime objects.
    jsonEncode(dspSettings);
  }

  static Map<String, Object?> _freezeMap(Map<String, Object?> value) =>
      Map<String, Object?>.unmodifiable(value.map(
        (key, item) => MapEntry(key, _freezeJsonValue(item)),
      ));

  static Object? _freezeJsonValue(Object? value) {
    if (value is Map) {
      return Map<String, Object?>.unmodifiable(value.map(
        (key, item) => MapEntry(key.toString(), _freezeJsonValue(item)),
      ));
    }
    if (value is List) {
      return List<Object?>.unmodifiable(value.map(_freezeJsonValue));
    }
    return value;
  }

  static int _integer(Object? value, String field) {
    if (value is! int) throw FormatException('Invalid integer field: $field.');
    return value;
  }

  static String _string(Object? value, String field) {
    if (value is! String || value.isEmpty) throw FormatException('Invalid string field: $field.');
    return value;
  }
}

class MixExportTrack {
  const MixExportTrack({
    required this.songId,
    required this.title,
    required this.artist,
    required this.album,
    required this.sourceUri,
    required this.durationMs,
  });

  final String songId;
  final String title;
  final String artist;
  final String album;
  final String sourceUri;
  final int durationMs;

  Map<String, Object?> toJson() => {
    'songId': songId, 'title': title, 'artist': artist, 'album': album,
    'sourceUri': sourceUri, 'durationMs': durationMs,
  };

  factory MixExportTrack.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('Invalid export track.');
    final map = Map<String, dynamic>.from(value);
    return MixExportTrack(
      songId: MixExportManifest._string(map['songId'], 'songId'),
      title: MixExportManifest._string(map['title'], 'title'),
      artist: MixExportManifest._string(map['artist'], 'artist'),
      album: MixExportManifest._string(map['album'], 'album'),
      sourceUri: MixExportManifest._string(map['sourceUri'], 'sourceUri'),
      durationMs: MixExportManifest._integer(map['durationMs'], 'durationMs'),
    );
  }
}

class MixExportTransition {
  const MixExportTransition({
    required this.outgoingSongId,
    required this.incomingSongId,
    required this.kind,
    required this.outgoingStartMs,
    required this.incomingStartMs,
    required this.durationMs,
    required this.confidence,
    required this.fallback,
    required this.fallbackReason,
    required this.steps,
  });

  final String outgoingSongId;
  final String incomingSongId;
  final String kind;
  final int outgoingStartMs;
  final int incomingStartMs;
  final int durationMs;
  final double confidence;
  final bool fallback;
  final String fallbackReason;
  final List<MixExportStep> steps;

  Map<String, Object?> toJson() => {
    'outgoingSongId': outgoingSongId, 'incomingSongId': incomingSongId,
    'kind': kind, 'outgoingStartMs': outgoingStartMs,
    'incomingStartMs': incomingStartMs, 'durationMs': durationMs,
    'confidence': confidence, 'fallback': fallback,
    'fallbackReason': fallbackReason,
    'steps': steps.map((step) => step.toJson()).toList(),
  };

  factory MixExportTransition.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('Invalid export transition.');
    final map = Map<String, dynamic>.from(value);
    final confidence = map['confidence'];
    if (confidence is! num || !confidence.isFinite) {
      throw const FormatException('Invalid transition confidence.');
    }
    final rawSteps = map['steps'];
    if (rawSteps is! List || map['fallback'] is! bool) {
      throw const FormatException('Invalid transition steps or fallback flag.');
    }
    return MixExportTransition(
      outgoingSongId: MixExportManifest._string(map['outgoingSongId'], 'outgoingSongId'),
      incomingSongId: MixExportManifest._string(map['incomingSongId'], 'incomingSongId'),
      kind: MixExportManifest._string(map['kind'], 'kind'),
      outgoingStartMs: MixExportManifest._integer(map['outgoingStartMs'], 'outgoingStartMs'),
      incomingStartMs: MixExportManifest._integer(map['incomingStartMs'], 'incomingStartMs'),
      durationMs: MixExportManifest._integer(map['durationMs'], 'durationMs'),
      confidence: confidence.toDouble(),
      fallback: map['fallback'] as bool,
      fallbackReason: map['fallbackReason'] is String ? map['fallbackReason'] as String : '',
      steps: rawSteps.map((step) => MixExportStep.fromJson(step)).toList(growable: false),
    );
  }
}

class MixExportStep {
  const MixExportStep({
    required this.action,
    required this.atMs,
    required this.parameters,
  });

  final String action;
  final int atMs;
  final Map<String, Object?> parameters;

  Map<String, Object?> toJson() => {'action': action, 'atMs': atMs, 'parameters': parameters};

  factory MixExportStep.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('Invalid export step.');
    final map = Map<String, dynamic>.from(value);
    final parameters = map['parameters'];
    if (parameters is! Map) throw const FormatException('Invalid export step parameters.');
    return MixExportStep(
      action: MixExportManifest._string(map['action'], 'action'),
      atMs: MixExportManifest._integer(map['atMs'], 'atMs'),
      parameters: MixExportManifest._freezeMap(
        Map<String, Object?>.from(parameters),
      ),
    );
  }
}
