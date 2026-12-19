import 'dart:convert';

import '../dj_engine/core/dj_types.dart';

/// One editable mix document shared by manual, automatic and hybrid creation.
enum MixCreationMode { manual, automatic, hybrid }

enum MixAutomationInterpolation { linear, step }

enum MixEnergyProgression { preserve, build, calm }

/// A single occurrence of a library song in a mix.
///
/// [id] identifies this occurrence, while [songId] identifies the library
/// source. The distinction intentionally permits the same song to appear
/// more than once with independent cues, gain and timeline placement.
class MixProjectTrack {
  MixProjectTrack({
    required this.id,
    required this.songId,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    this.sourceFingerprint,
    this.timelineStartMs,
    this.cueInMs = 0,
    this.cueOutMs,
    this.gainDb = 0,
    this.playbackRate = 1,
    this.included = true,
    this.locked = false,
  });

  final String id;
  final String songId;
  final String title;
  final String artist;
  final String album;
  final int durationMs;

  /// Optional identity evidence, never a substitute for [songId].
  final String? sourceFingerprint;

  /// Explicit mix-timeline placement; null means the planner may derive it.
  final int? timelineStartMs;
  final int cueInMs;
  final int? cueOutMs;
  final double gainDb;
  final double playbackRate;
  final bool included;
  final bool locked;

  int get effectiveCueOutMs => cueOutMs ?? durationMs;

  Map<String, Object?> toJson() => {
    'id': id,
    'songId': songId,
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': durationMs,
    'sourceFingerprint': sourceFingerprint,
    'timelineStartMs': timelineStartMs,
    'cueInMs': cueInMs,
    'cueOutMs': cueOutMs,
    'gainDb': gainDb,
    'playbackRate': playbackRate,
    'included': included,
    'locked': locked,
  };

  factory MixProjectTrack.fromJson(Object? raw) {
    final map = _objectMap(raw, 'track');
    return MixProjectTrack(
      id: _string(map['id'], 'track.id'),
      songId: _string(map['songId'], 'track.songId'),
      title: _string(map['title'], 'track.title', allowEmpty: true),
      artist: _string(map['artist'], 'track.artist', allowEmpty: true),
      album: _string(map['album'], 'track.album', allowEmpty: true),
      durationMs: _integer(map['durationMs'], 'track.durationMs'),
      sourceFingerprint: _nullableString(map['sourceFingerprint'], 'track.sourceFingerprint'),
      timelineStartMs: map['timelineStartMs'] == null
          ? null
          : _integer(map['timelineStartMs'], 'track.timelineStartMs'),
      cueInMs: _integer(map['cueInMs'] ?? 0, 'track.cueInMs'),
      cueOutMs: map['cueOutMs'] == null
          ? null
          : _integer(map['cueOutMs'], 'track.cueOutMs'),
      gainDb: _number(map['gainDb'] ?? 0, 'track.gainDb'),
      playbackRate: _number(map['playbackRate'] ?? 1, 'track.playbackRate'),
      included: _boolean(map['included'] ?? true, 'track.included'),
      locked: _boolean(map['locked'] ?? false, 'track.locked'),
    );
  }
}

/// A one-shot sound effect attached to a transition.
///
/// [offsetMs] is relative to the transition start. Asset paths are deliberately
/// not persisted: stable IDs resolve through the current bundled SFX catalogue.
class MixProjectSfxCue {
  const MixProjectSfxCue({
    required this.assetId,
    this.offsetMs = 0,
    this.gain = 0.08,
    this.enabled = true,
  });

  final String assetId;
  final int offsetMs;
  final double gain;
  final bool enabled;

  Map<String, Object?> toJson() => {
    'assetId': assetId,
    'offsetMs': offsetMs,
    'gain': gain,
    'enabled': enabled,
  };

  factory MixProjectSfxCue.fromJson(Object? raw) {
    final map = _objectMap(raw, 'transition SFX cue');
    return MixProjectSfxCue(
      assetId: _string(map['assetId'], 'sfxCue.assetId'),
      offsetMs: _integer(map['offsetMs'] ?? 0, 'sfxCue.offsetMs'),
      gain: _number(map['gain'] ?? 0.08, 'sfxCue.gain'),
      enabled: _boolean(map['enabled'] ?? true, 'sfxCue.enabled'),
    );
  }

  void validate({required int transitionDurationMs}) {
    if (!RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*
  final String id;
  final String outgoingTrackId;
  final String incomingTrackId;
  final DjTransitionKind kind;

  /// Transition start on the mix timeline, not a source-file cue position.
  final int startMs;
  final int durationMs;
  final bool locked;
  final Map<String, Object?> overrides;
  final List<MixProjectSfxCue> sfxCues;

  Map<String, Object?> toJson() => {
    'id': id,
    'outgoingTrackId': outgoingTrackId,
    'incomingTrackId': incomingTrackId,
    'kind': kind.name,
    'startMs': startMs,
    'durationMs': durationMs,
    'locked': locked,
    'overrides': overrides,
    'sfxCues': sfxCues.map((cue) => cue.toJson()).toList(growable: false),
  };

  factory MixProjectTransition.fromJson(Object? raw) {
    final map = _objectMap(raw, 'transition');
    final kindName = _string(map['kind'] ?? DjTransitionKind.safeCrossfade.name,
        'transition.kind');
    final kind = DjTransitionKind.values.where((value) => value.name == kindName);
    if (kind.isEmpty) {
      throw FormatException('Unknown transition kind: $kindName.');
    }
    final overrides = map['overrides'] == null
        ? <String, Object?>{}
        : _objectMap(map['overrides'], 'transition.overrides');
    final rawSfxCues = map['sfxCues'] ?? const [];
    if (rawSfxCues is! List) {
      throw const FormatException('Transition SFX cues must be a list.');
    }
    return MixProjectTransition(
      id: _string(map['id'], 'transition.id'),
      outgoingTrackId: _string(map['outgoingTrackId'], 'transition.outgoingTrackId'),
      incomingTrackId: _string(map['incomingTrackId'], 'transition.incomingTrackId'),
      kind: kind.first,
      startMs: _integer(map['startMs'] ?? 0, 'transition.startMs'),
      durationMs: _integer(map['durationMs'] ?? 6000, 'transition.durationMs'),
      locked: _boolean(map['locked'] ?? false, 'transition.locked'),
      overrides: Map<String, Object?>.from(overrides),
      sfxCues: rawSfxCues.map(MixProjectSfxCue.fromJson).toList(growable: false),
    );
  }
}

/// A reusable, serializable automation lane.
///
/// [targetId] is "global", a track occurrence ID, or a transition ID.
/// Parameter names remain strings so new DSP parameters can be added without
/// invalidating older project documents.
class MixAutomationLane {
  MixAutomationLane({
    required this.id,
    required this.targetId,
    required this.parameter,
    required this.points,
    this.interpolation = MixAutomationInterpolation.linear,
  });

  final String id;
  final String targetId;
  final String parameter;
  final List<MixAutomationPoint> points;
  final MixAutomationInterpolation interpolation;

  Map<String, Object?> toJson() => {
    'id': id,
    'targetId': targetId,
    'parameter': parameter,
    'interpolation': interpolation.name,
    'points': points.map((point) => point.toJson()).toList(growable: false),
  };

  factory MixAutomationLane.fromJson(Object? raw) {
    final map = _objectMap(raw, 'automation lane');
    final interpolationName = _string(
      map['interpolation'] ?? MixAutomationInterpolation.linear.name,
      'automation.interpolation',
    );
    final interpolation = MixAutomationInterpolation.values
        .where((value) => value.name == interpolationName);
    if (interpolation.isEmpty) {
      throw FormatException('Unknown automation interpolation: $interpolationName.');
    }
    final rawPoints = map['points'];
    if (rawPoints is! List) {
      throw const FormatException('Automation points must be a list.');
    }
    return MixAutomationLane(
      id: _string(map['id'], 'automation.id'),
      targetId: _string(map['targetId'], 'automation.targetId'),
      parameter: _string(map['parameter'], 'automation.parameter'),
      interpolation: interpolation.first,
      points: rawPoints.map(MixAutomationPoint.fromJson).toList(growable: false),
    );
  }
}

class MixAutomationPoint {
  const MixAutomationPoint({required this.timeMs, required this.value});

  final int timeMs;
  final double value;

  Map<String, Object?> toJson() => {'timeMs': timeMs, 'value': value};

  factory MixAutomationPoint.fromJson(Object? raw) {
    final map = _objectMap(raw, 'automation point');
    return MixAutomationPoint(
      timeMs: _integer(map['timeMs'], 'automation.timeMs'),
      value: _number(map['value'], 'automation.value'),
    );
  }
}

/// Global defaults. Per-track/per-transition overrides live on their owners.
class MixProjectSettings {
  const MixProjectSettings({
    this.targetDurationMs,
    this.transitionDurationMs = 6000,
    this.beatMatch = false,
    this.phraseAlign = false,
    this.energyProgression = MixEnergyProgression.preserve,
    this.normalize = false,
    this.peakCeilingDb = -1,
    this.sampleRate = 44100,
    this.channels = 2,
    this.bitrateKbps = 320,
  });

  final int? targetDurationMs;
  final int transitionDurationMs;
  final bool beatMatch;
  final bool phraseAlign;
  final MixEnergyProgression energyProgression;
  final bool normalize;
  final double peakCeilingDb;
  final int sampleRate;
  final int channels;
  final int bitrateKbps;

  Map<String, Object?> toJson() => {
    'targetDurationMs': targetDurationMs,
    'transitionDurationMs': transitionDurationMs,
    'beatMatch': beatMatch,
    'phraseAlign': phraseAlign,
    'energyProgression': energyProgression.name,
    'normalize': normalize,
    'peakCeilingDb': peakCeilingDb,
    'sampleRate': sampleRate,
    'channels': channels,
    'bitrateKbps': bitrateKbps,
  };

  factory MixProjectSettings.fromJson(Object? raw) {
    final map = _objectMap(raw, 'settings');
    final progressionName = _string(
      map['energyProgression'] ?? MixEnergyProgression.preserve.name,
      'settings.energyProgression',
    );
    final progression = MixEnergyProgression.values
        .where((value) => value.name == progressionName);
    if (progression.isEmpty) {
      throw FormatException('Unknown energy progression: $progressionName.');
    }
    return MixProjectSettings(
      targetDurationMs: map['targetDurationMs'] == null
          ? null
          : _integer(map['targetDurationMs'], 'settings.targetDurationMs'),
      transitionDurationMs: _integer(
        map['transitionDurationMs'] ?? 6000, 'settings.transitionDurationMs'),
      beatMatch: _boolean(map['beatMatch'] ?? false, 'settings.beatMatch'),
      phraseAlign: _boolean(map['phraseAlign'] ?? false, 'settings.phraseAlign'),
      energyProgression: progression.first,
      normalize: _boolean(map['normalize'] ?? false, 'settings.normalize'),
      peakCeilingDb: _number(map['peakCeilingDb'] ?? -1, 'settings.peakCeilingDb'),
      sampleRate: _integer(map['sampleRate'] ?? 44100, 'settings.sampleRate'),
      channels: _integer(map['channels'] ?? 2, 'settings.channels'),
      bitrateKbps: _integer(map['bitrateKbps'] ?? 320, 'settings.bitrateKbps'),
    );
  }

  void validate() {
    if (targetDurationMs != null && targetDurationMs! <= 0) {
      throw const FormatException('Target duration must be positive.');
    }
    if (transitionDurationMs < 0 || transitionDurationMs > 120000) {
      throw const FormatException('Transition duration is outside supported bounds.');
    }
    if (!peakCeilingDb.isFinite || peakCeilingDb < -12 || peakCeilingDb > 0) {
      throw const FormatException('Peak ceiling must be between -12 and 0 dB.');
    }
    if (!const {32000, 44100, 48000}.contains(sampleRate) ||
        channels != 2 ||
        !const {128, 192, 256, 320}.contains(bitrateKbps)) {
      throw const FormatException('Unsupported mix render configuration.');
    }
  }
}

/// Canonical, versioned and editable mix document.
///
/// The project stores stable library identities and metadata snapshots, not
/// live file handles or mutable player state. Source resolution happens when
/// a preview or export execution plan is prepared.
class MixProject {
  MixProject._({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.modifiedAt,
    required this.creationMode,
    required this.revision,
    required this.tracks,
    required this.transitions,
    required this.settings,
    required this.automation,
    required this.analysisSnapshotVersion,
    required this.rendererVersion,
    required this.exportIds,
    required this.sourcePlaylistId,
    required this.schemaVersion,
  });

  static const int currentSchemaVersion = 1;
  static const int maxTracks = 500;

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final MixCreationMode creationMode;
  final int revision;
  final List<MixProjectTrack> tracks;
  final List<MixProjectTransition> transitions;
  final MixProjectSettings settings;
  final List<MixAutomationLane> automation;
  final int analysisSnapshotVersion;
  final String rendererVersion;
  final List<String> exportIds;
  final String? sourcePlaylistId;
  final int schemaVersion;

  factory MixProject({
    required String id,
    required String name,
    required DateTime createdAt,
    DateTime? modifiedAt,
    MixCreationMode creationMode = MixCreationMode.manual,
    int revision = 1,
    List<MixProjectTrack> tracks = const [],
    List<MixProjectTransition> transitions = const [],
    MixProjectSettings settings = const MixProjectSettings(),
    List<MixAutomationLane> automation = const [],
    int analysisSnapshotVersion = 1,
    String rendererVersion = 'unassigned',
    List<String> exportIds = const [],
    String? sourcePlaylistId,
  }) {
    final project = MixProject._(
      id: id,
      name: name,
      createdAt: createdAt.toUtc(),
      modifiedAt: (modifiedAt ?? createdAt).toUtc(),
      creationMode: creationMode,
      revision: revision,
      tracks: List.unmodifiable(tracks),
      transitions: List.unmodifiable(transitions),
      settings: settings,
      automation: List.unmodifiable(automation),
      analysisSnapshotVersion: analysisSnapshotVersion,
      rendererVersion: rendererVersion,
      exportIds: List.unmodifiable(exportIds),
      sourcePlaylistId: sourcePlaylistId,
      schemaVersion: currentSchemaVersion,
    );
    project.validate();
    return project;
  }

  factory MixProject.fromJson(String raw) {
    final map = _objectMap(jsonDecode(raw), 'project');
    final schema = _integer(map['schemaVersion'], 'schemaVersion');
    if (schema != currentSchemaVersion) {
      throw FormatException('Unsupported mix project schema version: $schema.');
    }
    final modeName = _string(map['creationMode'], 'creationMode');
    final mode = MixCreationMode.values.where((value) => value.name == modeName);
    if (mode.isEmpty) throw FormatException('Unknown mix creation mode: $modeName.');
    final rawTracks = map['tracks'];
    final rawTransitions = map['transitions'];
    final rawAutomation = map['automation'] ?? const [];
    final rawExports = map['exportIds'] ?? const [];
    if (rawTracks is! List || rawTransitions is! List ||
        rawAutomation is! List || rawExports is! List) {
      throw const FormatException('Project collections must be lists.');
    }
    final project = MixProject._(
      id: _string(map['id'], 'id'),
      name: _string(map['name'], 'name'),
      createdAt: _date(map['createdAt'], 'createdAt'),
      modifiedAt: _date(map['modifiedAt'], 'modifiedAt'),
      creationMode: mode.first,
      revision: _integer(map['revision'], 'revision'),
      tracks: List.unmodifiable(rawTracks.map(MixProjectTrack.fromJson)),
      transitions: List.unmodifiable(rawTransitions.map(MixProjectTransition.fromJson)),
      settings: MixProjectSettings.fromJson(map['settings']),
      automation: List.unmodifiable(rawAutomation.map(MixAutomationLane.fromJson)),
      analysisSnapshotVersion: _integer(
        map['analysisSnapshotVersion'] ?? 1, 'analysisSnapshotVersion'),
      rendererVersion: _string(map['rendererVersion'] ?? 'unassigned', 'rendererVersion'),
      exportIds: List.unmodifiable(rawExports.map((value) => _string(value, 'exportId'))),
      sourcePlaylistId: _nullableString(map['sourcePlaylistId'], 'sourcePlaylistId'),
      schemaVersion: schema,
    );
    project.validate();
    return project;
  }

  String toJson() => jsonEncode({
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'modifiedAt': modifiedAt.toUtc().toIso8601String(),
    'creationMode': creationMode.name,
    'revision': revision,
    'sourcePlaylistId': sourcePlaylistId,
    'analysisSnapshotVersion': analysisSnapshotVersion,
    'rendererVersion': rendererVersion,
    'tracks': tracks.map((track) => track.toJson()).toList(growable: false),
    'transitions': transitions.map((transition) => transition.toJson()).toList(growable: false),
    'settings': settings.toJson(),
    'automation': automation.map((lane) => lane.toJson()).toList(growable: false),
    'exportIds': exportIds,
  });

  void validate() {
    if (id.trim().isEmpty || name.trim().isEmpty || name.length > 160) {
      throw const FormatException('Project ID and a name of at most 160 characters are required.');
    }
    if (schemaVersion != currentSchemaVersion || revision < 1 ||
        analysisSnapshotVersion < 1 || rendererVersion.trim().isEmpty) {
      throw const FormatException('Invalid project version or revision metadata.');
    }
    if (modifiedAt.isBefore(createdAt)) {
      throw const FormatException('Project modified time cannot precede creation time.');
    }
    if (tracks.length > maxTracks) {
      throw FormatException('A project cannot contain more than $maxTracks track occurrences.');
    }
    settings.validate();

    final trackById = <String, MixProjectTrack>{};
    for (final track in tracks) {
      if (track.id.trim().isEmpty || track.songId.trim().isEmpty ||
          track.durationMs <= 0 || track.title.length > 512 ||
          track.artist.length > 512 || track.album.length > 512) {
        throw const FormatException('Project contains an invalid track identity or metadata snapshot.');
      }
      if (trackById.containsKey(track.id)) {
        throw FormatException('Duplicate track occurrence ID: ${track.id}.');
      }
      if ((track.timelineStartMs != null && track.timelineStartMs! < 0) ||
          track.cueInMs < 0 || track.cueInMs >= track.durationMs ||
          track.effectiveCueOutMs <= track.cueInMs ||
          track.effectiveCueOutMs > track.durationMs) {
        throw FormatException('Track ${track.id} has invalid source cue positions.');
      }
      if (!track.gainDb.isFinite || track.gainDb < -60 || track.gainDb > 12 ||
          !track.playbackRate.isFinite || track.playbackRate < 0.5 ||
          track.playbackRate > 2) {
        throw FormatException('Track ${track.id} has unsupported gain or playback rate.');
      }
      trackById[track.id] = track;
    }

    final transitionIds = <String>{};
    for (final transition in transitions) {
      if (transition.id.trim().isEmpty || !transitionIds.add(transition.id)) {
        throw const FormatException('Transition IDs must be unique and non-empty.');
      }
      final outIndex = tracks.indexWhere((track) => track.id == transition.outgoingTrackId);
      final inIndex = tracks.indexWhere((track) => track.id == transition.incomingTrackId);
      if (outIndex < 0 || inIndex != outIndex + 1) {
        throw FormatException(
          'Transition ${transition.id} must connect adjacent track occurrences in order.',
        );
      }
      if (transition.startMs < 0 || transition.durationMs < 0 ||
          transition.durationMs > 120000) {
        throw FormatException('Transition ${transition.id} has invalid timeline timing.');
      }
      if (transition.sfxCues.length > 4) {
        throw FormatException('Transition ${transition.id} cannot contain more than four SFX cues.');
      }
      final effectiveTransitionDurationMs = transition.durationMs == 0
          ? settings.transitionDurationMs
          : transition.durationMs;
      for (final cue in transition.sfxCues) {
        cue.validate(transitionDurationMs: effectiveTransitionDurationMs);
      }
      jsonEncode(transition.overrides);
    }

    final automationIds = <String>{};
    final targets = <String>{'global', ...trackById.keys, ...transitionIds};
    for (final lane in automation) {
      if (lane.id.trim().isEmpty || !automationIds.add(lane.id) ||
          lane.parameter.trim().isEmpty || !targets.contains(lane.targetId)) {
        throw const FormatException('Automation lane has an invalid identity or target.');
      }
      if (lane.points.isEmpty) {
        throw FormatException('Automation lane ${lane.id} must contain at least one point.');
      }
      var previousTime = -1;
      for (final point in lane.points) {
        if (point.timeMs < 0 || point.timeMs <= previousTime || !point.value.isFinite) {
          throw FormatException('Automation lane ${lane.id} has invalid or unordered points.');
        }
        previousTime = point.timeMs;
      }
    }
    if (exportIds.any((value) => value.trim().isEmpty) ||
        exportIds.toSet().length != exportIds.length) {
      throw const FormatException('Export references must be unique and non-empty.');
    }
    if (sourcePlaylistId != null && sourcePlaylistId!.trim().isEmpty) {
      throw const FormatException('Source playlist ID cannot be blank.');
    }
    // Ensure the complete document is JSON-safe before persistence.
    jsonEncode(toJson());
  }
}

Map<String, Object?> _objectMap(Object? raw, String field) {
  if (raw is! Map) throw FormatException('Invalid $field object.');
  return Map<String, Object?>.from(raw);
}

String? _nullableString(Object? value, String field) {
  if (value == null) return null;
  if (value is! String) throw FormatException('Invalid string field: $field.');
  return value;
}

String _string(Object? value, String field, {bool allowEmpty = false}) {
  if (value is! String || (!allowEmpty && value.trim().isEmpty)) {
    throw FormatException('Invalid string field: $field.');
  }
  return value;
}

int _integer(Object? value, String field) {
  if (value is! int) throw FormatException('Invalid integer field: $field.');
  return value;
}

double _number(Object? value, String field) {
  if (value is! num || !value.isFinite) throw FormatException('Invalid number field: $field.');
  return value.toDouble();
}

bool _boolean(Object? value, String field) {
  if (value is! bool) throw FormatException('Invalid boolean field: $field.');
  return value;
}

DateTime _date(Object? value, String field) {
  if (value is! String) throw FormatException('Invalid date field: $field.');
  final parsed = DateTime.tryParse(value);
  if (parsed == null || !parsed.isUtc) {
    throw FormatException('Date field $field must be a valid UTC timestamp.');
  }
  return parsed;
}

Map<String, Object?> _freezeMap(Map<String, Object?> value) =>
    Map<String, Object?>.unmodifiable(value.map(
      (key, item) => MapEntry(key, _freezeJsonValue(item)),
    ));

Object? _freezeJsonValue(Object? value) {
  if (value is Map) {
    return Map<String, Object?>.unmodifiable(value.map(
      (key, item) => MapEntry(key.toString(), _freezeJsonValue(item)),
    ));
  }
  if (value is List) {
    return List<Object?>.unmodifiable(value.map(_freezeJsonValue));
  }
  if (value is num || value is String || value is bool || value == null) return value;
  throw const FormatException('Project override contains a non-JSON value.');
}
).hasMatch(assetId) ||
        offsetMs < 0 ||
        offsetMs >= transitionDurationMs ||
        !gain.isFinite ||
        gain <= 0 ||
        gain > 0.12) {
      throw const FormatException('Transition SFX cue has an invalid asset ID, position, or gain.');
    }
  }
}

/// Transition between two adjacent track occurrences in the current order.
class MixProjectTransition {
  MixProjectTransition({
    required this.id,
    required this.outgoingTrackId,
    required this.incomingTrackId,
    this.kind = DjTransitionKind.safeCrossfade,
    this.startMs = 0,
    this.durationMs = 6000,
    this.locked = false,
    List<MixProjectSfxCue> sfxCues = const [],
    Map<String, Object?> overrides = const {},
  }) : overrides = _freezeMap(overrides),
       sfxCues = List.unmodifiable(sfxCues);

  final String id;
  final String outgoingTrackId;
  final String incomingTrackId;
  final DjTransitionKind kind;

  /// Transition start on the mix timeline, not a source-file cue position.
  final int startMs;
  final int durationMs;
  final bool locked;
  final Map<String, Object?> overrides;

  Map<String, Object?> toJson() => {
    'id': id,
    'outgoingTrackId': outgoingTrackId,
    'incomingTrackId': incomingTrackId,
    'kind': kind.name,
    'startMs': startMs,
    'durationMs': durationMs,
    'locked': locked,
    'overrides': overrides,
  };

  factory MixProjectTransition.fromJson(Object? raw) {
    final map = _objectMap(raw, 'transition');
    final kindName = _string(map['kind'] ?? DjTransitionKind.safeCrossfade.name,
        'transition.kind');
    final kind = DjTransitionKind.values.where((value) => value.name == kindName);
    if (kind.isEmpty) {
      throw FormatException('Unknown transition kind: $kindName.');
    }
    final overrides = map['overrides'] == null
        ? <String, Object?>{}
        : _objectMap(map['overrides'], 'transition.overrides');
    return MixProjectTransition(
      id: _string(map['id'], 'transition.id'),
      outgoingTrackId: _string(map['outgoingTrackId'], 'transition.outgoingTrackId'),
      incomingTrackId: _string(map['incomingTrackId'], 'transition.incomingTrackId'),
      kind: kind.first,
      startMs: _integer(map['startMs'] ?? 0, 'transition.startMs'),
      durationMs: _integer(map['durationMs'] ?? 6000, 'transition.durationMs'),
      locked: _boolean(map['locked'] ?? false, 'transition.locked'),
      overrides: Map<String, Object?>.from(overrides),
    );
  }
}

/// A reusable, serializable automation lane.
///
/// [targetId] is "global", a track occurrence ID, or a transition ID.
/// Parameter names remain strings so new DSP parameters can be added without
/// invalidating older project documents.
class MixAutomationLane {
  MixAutomationLane({
    required this.id,
    required this.targetId,
    required this.parameter,
    required this.points,
    this.interpolation = MixAutomationInterpolation.linear,
  });

  final String id;
  final String targetId;
  final String parameter;
  final List<MixAutomationPoint> points;
  final MixAutomationInterpolation interpolation;

  Map<String, Object?> toJson() => {
    'id': id,
    'targetId': targetId,
    'parameter': parameter,
    'interpolation': interpolation.name,
    'points': points.map((point) => point.toJson()).toList(growable: false),
  };

  factory MixAutomationLane.fromJson(Object? raw) {
    final map = _objectMap(raw, 'automation lane');
    final interpolationName = _string(
      map['interpolation'] ?? MixAutomationInterpolation.linear.name,
      'automation.interpolation',
    );
    final interpolation = MixAutomationInterpolation.values
        .where((value) => value.name == interpolationName);
    if (interpolation.isEmpty) {
      throw FormatException('Unknown automation interpolation: $interpolationName.');
    }
    final rawPoints = map['points'];
    if (rawPoints is! List) {
      throw const FormatException('Automation points must be a list.');
    }
    return MixAutomationLane(
      id: _string(map['id'], 'automation.id'),
      targetId: _string(map['targetId'], 'automation.targetId'),
      parameter: _string(map['parameter'], 'automation.parameter'),
      interpolation: interpolation.first,
      points: rawPoints.map(MixAutomationPoint.fromJson).toList(growable: false),
    );
  }
}

class MixAutomationPoint {
  const MixAutomationPoint({required this.timeMs, required this.value});

  final int timeMs;
  final double value;

  Map<String, Object?> toJson() => {'timeMs': timeMs, 'value': value};

  factory MixAutomationPoint.fromJson(Object? raw) {
    final map = _objectMap(raw, 'automation point');
    return MixAutomationPoint(
      timeMs: _integer(map['timeMs'], 'automation.timeMs'),
      value: _number(map['value'], 'automation.value'),
    );
  }
}

/// Global defaults. Per-track/per-transition overrides live on their owners.
class MixProjectSettings {
  const MixProjectSettings({
    this.targetDurationMs,
    this.transitionDurationMs = 6000,
    this.beatMatch = false,
    this.phraseAlign = false,
    this.energyProgression = MixEnergyProgression.preserve,
    this.normalize = false,
    this.peakCeilingDb = -1,
    this.sampleRate = 44100,
    this.channels = 2,
    this.bitrateKbps = 320,
  });

  final int? targetDurationMs;
  final int transitionDurationMs;
  final bool beatMatch;
  final bool phraseAlign;
  final MixEnergyProgression energyProgression;
  final bool normalize;
  final double peakCeilingDb;
  final int sampleRate;
  final int channels;
  final int bitrateKbps;

  Map<String, Object?> toJson() => {
    'targetDurationMs': targetDurationMs,
    'transitionDurationMs': transitionDurationMs,
    'beatMatch': beatMatch,
    'phraseAlign': phraseAlign,
    'energyProgression': energyProgression.name,
    'normalize': normalize,
    'peakCeilingDb': peakCeilingDb,
    'sampleRate': sampleRate,
    'channels': channels,
    'bitrateKbps': bitrateKbps,
  };

  factory MixProjectSettings.fromJson(Object? raw) {
    final map = _objectMap(raw, 'settings');
    final progressionName = _string(
      map['energyProgression'] ?? MixEnergyProgression.preserve.name,
      'settings.energyProgression',
    );
    final progression = MixEnergyProgression.values
        .where((value) => value.name == progressionName);
    if (progression.isEmpty) {
      throw FormatException('Unknown energy progression: $progressionName.');
    }
    return MixProjectSettings(
      targetDurationMs: map['targetDurationMs'] == null
          ? null
          : _integer(map['targetDurationMs'], 'settings.targetDurationMs'),
      transitionDurationMs: _integer(
        map['transitionDurationMs'] ?? 6000, 'settings.transitionDurationMs'),
      beatMatch: _boolean(map['beatMatch'] ?? false, 'settings.beatMatch'),
      phraseAlign: _boolean(map['phraseAlign'] ?? false, 'settings.phraseAlign'),
      energyProgression: progression.first,
      normalize: _boolean(map['normalize'] ?? false, 'settings.normalize'),
      peakCeilingDb: _number(map['peakCeilingDb'] ?? -1, 'settings.peakCeilingDb'),
      sampleRate: _integer(map['sampleRate'] ?? 44100, 'settings.sampleRate'),
      channels: _integer(map['channels'] ?? 2, 'settings.channels'),
      bitrateKbps: _integer(map['bitrateKbps'] ?? 320, 'settings.bitrateKbps'),
    );
  }

  void validate() {
    if (targetDurationMs != null && targetDurationMs! <= 0) {
      throw const FormatException('Target duration must be positive.');
    }
    if (transitionDurationMs < 0 || transitionDurationMs > 120000) {
      throw const FormatException('Transition duration is outside supported bounds.');
    }
    if (!peakCeilingDb.isFinite || peakCeilingDb < -12 || peakCeilingDb > 0) {
      throw const FormatException('Peak ceiling must be between -12 and 0 dB.');
    }
    if (!const {32000, 44100, 48000}.contains(sampleRate) ||
        channels != 2 ||
        !const {128, 192, 256, 320}.contains(bitrateKbps)) {
      throw const FormatException('Unsupported mix render configuration.');
    }
  }
}

/// Canonical, versioned and editable mix document.
///
/// The project stores stable library identities and metadata snapshots, not
/// live file handles or mutable player state. Source resolution happens when
/// a preview or export execution plan is prepared.
class MixProject {
  MixProject._({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.modifiedAt,
    required this.creationMode,
    required this.revision,
    required this.tracks,
    required this.transitions,
    required this.settings,
    required this.automation,
    required this.analysisSnapshotVersion,
    required this.rendererVersion,
    required this.exportIds,
    required this.sourcePlaylistId,
    required this.schemaVersion,
  });

  static const int currentSchemaVersion = 1;
  static const int maxTracks = 500;

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final MixCreationMode creationMode;
  final int revision;
  final List<MixProjectTrack> tracks;
  final List<MixProjectTransition> transitions;
  final MixProjectSettings settings;
  final List<MixAutomationLane> automation;
  final int analysisSnapshotVersion;
  final String rendererVersion;
  final List<String> exportIds;
  final String? sourcePlaylistId;
  final int schemaVersion;

  factory MixProject({
    required String id,
    required String name,
    required DateTime createdAt,
    DateTime? modifiedAt,
    MixCreationMode creationMode = MixCreationMode.manual,
    int revision = 1,
    List<MixProjectTrack> tracks = const [],
    List<MixProjectTransition> transitions = const [],
    MixProjectSettings settings = const MixProjectSettings(),
    List<MixAutomationLane> automation = const [],
    int analysisSnapshotVersion = 1,
    String rendererVersion = 'unassigned',
    List<String> exportIds = const [],
    String? sourcePlaylistId,
  }) {
    final project = MixProject._(
      id: id,
      name: name,
      createdAt: createdAt.toUtc(),
      modifiedAt: (modifiedAt ?? createdAt).toUtc(),
      creationMode: creationMode,
      revision: revision,
      tracks: List.unmodifiable(tracks),
      transitions: List.unmodifiable(transitions),
      settings: settings,
      automation: List.unmodifiable(automation),
      analysisSnapshotVersion: analysisSnapshotVersion,
      rendererVersion: rendererVersion,
      exportIds: List.unmodifiable(exportIds),
      sourcePlaylistId: sourcePlaylistId,
      schemaVersion: currentSchemaVersion,
    );
    project.validate();
    return project;
  }

  factory MixProject.fromJson(String raw) {
    final map = _objectMap(jsonDecode(raw), 'project');
    final schema = _integer(map['schemaVersion'], 'schemaVersion');
    if (schema != currentSchemaVersion) {
      throw FormatException('Unsupported mix project schema version: $schema.');
    }
    final modeName = _string(map['creationMode'], 'creationMode');
    final mode = MixCreationMode.values.where((value) => value.name == modeName);
    if (mode.isEmpty) throw FormatException('Unknown mix creation mode: $modeName.');
    final rawTracks = map['tracks'];
    final rawTransitions = map['transitions'];
    final rawAutomation = map['automation'] ?? const [];
    final rawExports = map['exportIds'] ?? const [];
    if (rawTracks is! List || rawTransitions is! List ||
        rawAutomation is! List || rawExports is! List) {
      throw const FormatException('Project collections must be lists.');
    }
    final project = MixProject._(
      id: _string(map['id'], 'id'),
      name: _string(map['name'], 'name'),
      createdAt: _date(map['createdAt'], 'createdAt'),
      modifiedAt: _date(map['modifiedAt'], 'modifiedAt'),
      creationMode: mode.first,
      revision: _integer(map['revision'], 'revision'),
      tracks: List.unmodifiable(rawTracks.map(MixProjectTrack.fromJson)),
      transitions: List.unmodifiable(rawTransitions.map(MixProjectTransition.fromJson)),
      settings: MixProjectSettings.fromJson(map['settings']),
      automation: List.unmodifiable(rawAutomation.map(MixAutomationLane.fromJson)),
      analysisSnapshotVersion: _integer(
        map['analysisSnapshotVersion'] ?? 1, 'analysisSnapshotVersion'),
      rendererVersion: _string(map['rendererVersion'] ?? 'unassigned', 'rendererVersion'),
      exportIds: List.unmodifiable(rawExports.map((value) => _string(value, 'exportId'))),
      sourcePlaylistId: _nullableString(map['sourcePlaylistId'], 'sourcePlaylistId'),
      schemaVersion: schema,
    );
    project.validate();
    return project;
  }

  String toJson() => jsonEncode({
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'modifiedAt': modifiedAt.toUtc().toIso8601String(),
    'creationMode': creationMode.name,
    'revision': revision,
    'sourcePlaylistId': sourcePlaylistId,
    'analysisSnapshotVersion': analysisSnapshotVersion,
    'rendererVersion': rendererVersion,
    'tracks': tracks.map((track) => track.toJson()).toList(growable: false),
    'transitions': transitions.map((transition) => transition.toJson()).toList(growable: false),
    'settings': settings.toJson(),
    'automation': automation.map((lane) => lane.toJson()).toList(growable: false),
    'exportIds': exportIds,
  });

  void validate() {
    if (id.trim().isEmpty || name.trim().isEmpty || name.length > 160) {
      throw const FormatException('Project ID and a name of at most 160 characters are required.');
    }
    if (schemaVersion != currentSchemaVersion || revision < 1 ||
        analysisSnapshotVersion < 1 || rendererVersion.trim().isEmpty) {
      throw const FormatException('Invalid project version or revision metadata.');
    }
    if (modifiedAt.isBefore(createdAt)) {
      throw const FormatException('Project modified time cannot precede creation time.');
    }
    if (tracks.length > maxTracks) {
      throw FormatException('A project cannot contain more than $maxTracks track occurrences.');
    }
    settings.validate();

    final trackById = <String, MixProjectTrack>{};
    for (final track in tracks) {
      if (track.id.trim().isEmpty || track.songId.trim().isEmpty ||
          track.durationMs <= 0 || track.title.length > 512 ||
          track.artist.length > 512 || track.album.length > 512) {
        throw const FormatException('Project contains an invalid track identity or metadata snapshot.');
      }
      if (trackById.containsKey(track.id)) {
        throw FormatException('Duplicate track occurrence ID: ${track.id}.');
      }
      if ((track.timelineStartMs != null && track.timelineStartMs! < 0) ||
          track.cueInMs < 0 || track.cueInMs >= track.durationMs ||
          track.effectiveCueOutMs <= track.cueInMs ||
          track.effectiveCueOutMs > track.durationMs) {
        throw FormatException('Track ${track.id} has invalid source cue positions.');
      }
      if (!track.gainDb.isFinite || track.gainDb < -60 || track.gainDb > 12 ||
          !track.playbackRate.isFinite || track.playbackRate < 0.5 ||
          track.playbackRate > 2) {
        throw FormatException('Track ${track.id} has unsupported gain or playback rate.');
      }
      trackById[track.id] = track;
    }

    final transitionIds = <String>{};
    for (final transition in transitions) {
      if (transition.id.trim().isEmpty || !transitionIds.add(transition.id)) {
        throw const FormatException('Transition IDs must be unique and non-empty.');
      }
      final outIndex = tracks.indexWhere((track) => track.id == transition.outgoingTrackId);
      final inIndex = tracks.indexWhere((track) => track.id == transition.incomingTrackId);
      if (outIndex < 0 || inIndex != outIndex + 1) {
        throw FormatException(
          'Transition ${transition.id} must connect adjacent track occurrences in order.',
        );
      }
      if (transition.startMs < 0 || transition.durationMs < 0 ||
          transition.durationMs > 120000) {
        throw FormatException('Transition ${transition.id} has invalid timeline timing.');
      }
      jsonEncode(transition.overrides);
    }

    final automationIds = <String>{};
    final targets = <String>{'global', ...trackById.keys, ...transitionIds};
    for (final lane in automation) {
      if (lane.id.trim().isEmpty || !automationIds.add(lane.id) ||
          lane.parameter.trim().isEmpty || !targets.contains(lane.targetId)) {
        throw const FormatException('Automation lane has an invalid identity or target.');
      }
      if (lane.points.isEmpty) {
        throw FormatException('Automation lane ${lane.id} must contain at least one point.');
      }
      var previousTime = -1;
      for (final point in lane.points) {
        if (point.timeMs < 0 || point.timeMs <= previousTime || !point.value.isFinite) {
          throw FormatException('Automation lane ${lane.id} has invalid or unordered points.');
        }
        previousTime = point.timeMs;
      }
    }
    if (exportIds.any((value) => value.trim().isEmpty) ||
        exportIds.toSet().length != exportIds.length) {
      throw const FormatException('Export references must be unique and non-empty.');
    }
    if (sourcePlaylistId != null && sourcePlaylistId!.trim().isEmpty) {
      throw const FormatException('Source playlist ID cannot be blank.');
    }
    // Ensure the complete document is JSON-safe before persistence.
    jsonEncode(toJson());
  }
}

Map<String, Object?> _objectMap(Object? raw, String field) {
  if (raw is! Map) throw FormatException('Invalid $field object.');
  return Map<String, Object?>.from(raw);
}

String? _nullableString(Object? value, String field) {
  if (value == null) return null;
  if (value is! String) throw FormatException('Invalid string field: $field.');
  return value;
}

String _string(Object? value, String field, {bool allowEmpty = false}) {
  if (value is! String || (!allowEmpty && value.trim().isEmpty)) {
    throw FormatException('Invalid string field: $field.');
  }
  return value;
}

int _integer(Object? value, String field) {
  if (value is! int) throw FormatException('Invalid integer field: $field.');
  return value;
}

double _number(Object? value, String field) {
  if (value is! num || !value.isFinite) throw FormatException('Invalid number field: $field.');
  return value.toDouble();
}

bool _boolean(Object? value, String field) {
  if (value is! bool) throw FormatException('Invalid boolean field: $field.');
  return value;
}

DateTime _date(Object? value, String field) {
  if (value is! String) throw FormatException('Invalid date field: $field.');
  final parsed = DateTime.tryParse(value);
  if (parsed == null || !parsed.isUtc) {
    throw FormatException('Date field $field must be a valid UTC timestamp.');
  }
  return parsed;
}

Map<String, Object?> _freezeMap(Map<String, Object?> value) =>
    Map<String, Object?>.unmodifiable(value.map(
      (key, item) => MapEntry(key, _freezeJsonValue(item)),
    ));

Object? _freezeJsonValue(Object? value) {
  if (value is Map) {
    return Map<String, Object?>.unmodifiable(value.map(
      (key, item) => MapEntry(key.toString(), _freezeJsonValue(item)),
    ));
  }
  if (value is List) {
    return List<Object?>.unmodifiable(value.map(_freezeJsonValue));
  }
  if (value is num || value is String || value is bool || value == null) return value;
  throw const FormatException('Project override contains a non-JSON value.');
}
