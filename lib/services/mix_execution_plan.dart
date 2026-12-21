import 'dart:convert';

import '../dj_engine/core/dj_types.dart';
import '../models/mix_project.dart';

enum MixPlanIssueSeverity { warning, error }

class MixPlanIssue {
  const MixPlanIssue({required this.code, required this.message, required this.severity, this.trackId, this.transitionId});
  final String code;
  final String message;
  final MixPlanIssueSeverity severity;
  final String? trackId;
  final String? transitionId;
  Map<String, Object?> toJson() => {'code': code, 'message': message, 'severity': severity.name, if (trackId != null) 'trackId': trackId, if (transitionId != null) 'transitionId': transitionId};
}

class MixExecutionTrack {
  const MixExecutionTrack({required this.occurrenceId, required this.songId, required this.title, required this.artist, required this.album, required this.sourceFingerprint, required this.sourceStartMs, required this.sourceEndMs, required this.sourceDurationMs, required this.outputStartMs, required this.outputDurationMs, required this.gainDb, required this.playbackRate, required this.locked});
  final String occurrenceId, songId, title, artist, album;
  final String? sourceFingerprint;
  final int sourceStartMs, sourceEndMs, sourceDurationMs, outputStartMs, outputDurationMs;
  final double gainDb, playbackRate;
  final bool locked;
  int get outputEndMs => outputStartMs + outputDurationMs;
  Map<String, Object?> toJson() => {'occurrenceId': occurrenceId, 'songId': songId, 'title': title, 'artist': artist, 'album': album, 'sourceFingerprint': sourceFingerprint, 'sourceStartMs': sourceStartMs, 'sourceEndMs': sourceEndMs, 'sourceDurationMs': sourceDurationMs, 'outputStartMs': outputStartMs, 'outputDurationMs': outputDurationMs, 'gainDb': gainDb, 'playbackRate': playbackRate, 'locked': locked};
}

class MixExecutionSfxCue {
  const MixExecutionSfxCue({
    required this.assetId,
    required this.offsetMs,
    required this.gain,
    required this.enabled,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
  });

  final String assetId;
  final int offsetMs;
  final double gain;
  final int fadeInMs;
  final int fadeOutMs;
  final bool enabled;

  int outputTimeMs(int transitionStartMs) => transitionStartMs + offsetMs;

  Map<String, Object?> toJson() => {
    'assetId': assetId,
    'offsetMs': offsetMs,
    'gain': gain,
    'fadeInMs': fadeInMs,
    'fadeOutMs': fadeOutMs,
    'enabled': enabled,
  };
}

/// Planned instructions only: this object does not claim that any DSP ran.
class MixExecutionTransition {
  MixExecutionTransition({required this.id, required this.outgoingOccurrenceId, required this.incomingOccurrenceId, required this.kind, required this.startMs, required this.durationMs, required this.fallback, required this.fallbackReason, required this.locked, required List<MixExecutionSfxCue> sfxCues, required Map<String, Object?> overrides}) : overrides = Map<String, Object?>.unmodifiable(overrides), sfxCues = List.unmodifiable(sfxCues);
  final String id, outgoingOccurrenceId, incomingOccurrenceId, fallbackReason;
  final DjTransitionKind kind;
  final int startMs, durationMs;
  final bool fallback, locked;
  final Map<String, Object?> overrides;
  final List<MixExecutionSfxCue> sfxCues;
  int get endMs => startMs + durationMs;
  Map<String, Object?> toJson() => {'id': id, 'outgoingOccurrenceId': outgoingOccurrenceId, 'incomingOccurrenceId': incomingOccurrenceId, 'kind': kind.name, 'startMs': startMs, 'durationMs': durationMs, 'fallback': fallback, 'fallbackReason': fallbackReason, 'locked': locked, 'overrides': overrides, 'sfxCues': sfxCues.map((cue) => cue.toJson()).toList(growable: false)};
}

class MixExecutionPlan {
  MixExecutionPlan({required this.projectId, required this.projectRevision, required this.rendererVersion, required this.sampleRate, required this.channels, required this.bitrateKbps, required this.tracks, required this.transitions, required this.automation, required this.issues, required this.settings, required this.totalDurationMs, required this.targetDurationMs});
  final String projectId, rendererVersion;
  final int projectRevision, sampleRate, channels, bitrateKbps, totalDurationMs;
  final int? targetDurationMs;
  final List<MixExecutionTrack> tracks;
  final List<MixExecutionTransition> transitions;
  final List<MixAutomationLane> automation;
  final List<MixPlanIssue> issues;
  final Map<String, Object?> settings;
  bool get isValid => issues.every((issue) => issue.severity != MixPlanIssueSeverity.error);
  bool get canRender => isValid && tracks.isNotEmpty;
  Map<String, Object?> toJson() => {'schemaVersion': 1, 'projectId': projectId, 'projectRevision': projectRevision, 'rendererVersion': rendererVersion, 'sampleRate': sampleRate, 'channels': channels, 'bitrateKbps': bitrateKbps, 'totalDurationMs': totalDurationMs, 'targetDurationMs': targetDurationMs, 'tracks': tracks.map((v) => v.toJson()).toList(), 'transitions': transitions.map((v) => v.toJson()).toList(), 'automation': automation.map((v) => v.toJson()).toList(), 'settings': settings, 'issues': issues.map((v) => v.toJson()).toList()};
  String toJsonString() => jsonEncode(toJson());
}

class MixExecutionPlanCompiler {
  const MixExecutionPlanCompiler();

  MixExecutionPlan compile(MixProject project) {
    project.validate();
    final issues = <MixPlanIssue>[];
    final active = project.tracks.where((track) => track.included).toList();
    final plannedTracks = <MixExecutionTrack>[];
    final plannedTransitions = <MixExecutionTransition>[];
    if (active.isEmpty) {
      issues.add(const MixPlanIssue(code: 'no_included_tracks', message: 'The project has no included tracks.', severity: MixPlanIssueSeverity.error));
    }

    for (var index = 0; index < active.length; index++) {
      final track = active[index];
      final sourceStart = track.cueInMs;
      final sourceEnd = track.effectiveCueOutMs;
      final outputDuration = ((sourceEnd - sourceStart) / track.playbackRate).round();
      final outgoing = index > 0 ? active[index - 1] : null;
      MixProjectTransition? authored;
      var outputStart = track.timelineStartMs ?? 0;

      // The first included occurrence defines the output origin. A positive
      // authored timeline offset cannot be represented by the current native
      // renderer contract, so block it here instead of deferring failure.
      if (index == 0 && track.timelineStartMs != null &&
          track.timelineStartMs! > 0) {
        issues.add(MixPlanIssue(
          code: 'unsupported_initial_track_offset',
          message: 'The first included track must start at timeline zero; adjust its timeline placement before rendering.',
          severity: MixPlanIssueSeverity.error,
          trackId: track.id,
        ));
      }

      if (outgoing != null) {
        authored = _transitionBetween(project.transitions, outgoing.id, track.id);
        final requestedDuration = authored == null || authored.durationMs == 0 ? project.settings.transitionDurationMs : authored.durationMs;
        if (requestedDuration <= 0) {
          issues.add(MixPlanIssue(
            code: 'unsupported_zero_duration_transition',
            message: 'This renderer requires a positive transition duration. Hard-cut transitions are not supported yet.',
            severity: MixPlanIssueSeverity.error,
            trackId: track.id,
            transitionId: authored?.id,
          ));
        }
        final previous = plannedTracks.last;
        final derivedStart = previous.outputEndMs - requestedDuration;
        if (track.timelineStartMs != null) {
          outputStart = track.timelineStartMs!;
          if (authored != null && authored.startMs > 0 && authored.startMs != outputStart) {
            issues.add(MixPlanIssue(code: 'conflicting_transition_start', message: 'Track placement and transition start specify different timeline positions.', severity: MixPlanIssueSeverity.error, trackId: track.id, transitionId: authored.id));
          }
        } else if (authored != null && authored.startMs > 0) {
          outputStart = authored.startMs;
        } else {
          outputStart = derivedStart;
        }

        final originalOutgoingIndex = project.tracks.indexWhere((v) => v.id == outgoing.id);
        final originalIncomingIndex = project.tracks.indexWhere((v) => v.id == track.id);
        final missingPair = authored == null || originalIncomingIndex != originalOutgoingIndex + 1;
        final fallbackReason = missingPair
            ? (authored == null && originalIncomingIndex != originalOutgoingIndex + 1
                ? 'excluded_track_created_new_adjacency'
                : 'missing_transition_for_included_pair')
            : '';
        if (outputStart < 0 || outputStart < previous.outputStartMs) {
          issues.add(MixPlanIssue(code: 'invalid_track_placement', message: 'Incoming track starts before the outgoing track timeline.', severity: MixPlanIssueSeverity.error, trackId: track.id, transitionId: authored?.id));
          outputStart = previous.outputEndMs;
        }
        final actualOverlap = previous.outputEndMs - outputStart;
        if (requestedDuration > 0 && actualOverlap < requestedDuration) {
          issues.add(MixPlanIssue(code: 'transition_exceeds_outgoing_window', message: 'The requested transition does not fit inside the outgoing track window.', severity: MixPlanIssueSeverity.error, trackId: track.id, transitionId: authored?.id));
        }
        if (requestedDuration > outputDuration) {
          issues.add(MixPlanIssue(code: 'transition_exceeds_incoming_window', message: 'The requested transition is longer than the incoming track output.', severity: MixPlanIssueSeverity.error, trackId: track.id, transitionId: authored?.id));
        }
        if (outputStart > previous.outputEndMs) {
          issues.add(MixPlanIssue(code: 'timeline_gap', message: 'A gap exists between adjacent tracks; silence handling is not yet part of this plan.', severity: MixPlanIssueSeverity.warning, trackId: track.id, transitionId: authored?.id));
        }
        if (plannedTransitions.isNotEmpty &&
            outputStart < plannedTransitions.last.endMs) {
          issues.add(MixPlanIssue(
            code: 'transition_windows_overlap',
            message: 'Adjacent transition windows overlap; triple-track rendering is not supported by this execution plan.',
            severity: MixPlanIssueSeverity.error,
            trackId: track.id,
            transitionId: authored?.id,
          ));
        }
        plannedTransitions.add(MixExecutionTransition(
          id: authored?.id ?? 'generated:' + outgoing.id + '->' + track.id,
          outgoingOccurrenceId: outgoing.id,
          incomingOccurrenceId: track.id,
          kind: missingPair ? DjTransitionKind.safeCrossfade : authored!.kind,
          startMs: outputStart,
          durationMs: requestedDuration.clamp(0, outputDuration).toInt(),
          fallback: missingPair,
          fallbackReason: fallbackReason,
          locked: authored?.locked ?? false,
          overrides: authored?.overrides ?? const {},
          sfxCues: missingPair
              ? const []
              : (authored?.sfxCues ?? const [])
                  .map((cue) => MixExecutionSfxCue(
                    assetId: cue.assetId,
                    offsetMs: cue.offsetMs,
                    gain: cue.gain,
                    enabled: cue.enabled,
                    fadeInMs: cue.fadeInMs,
                    fadeOutMs: cue.fadeOutMs,
                  ))
                  .toList(growable: false),
        ));
      }

      plannedTracks.add(MixExecutionTrack(
        occurrenceId: track.id, songId: track.songId, title: track.title, artist: track.artist, album: track.album,
        sourceFingerprint: track.sourceFingerprint, sourceStartMs: sourceStart, sourceEndMs: sourceEnd,
        sourceDurationMs: track.durationMs, outputStartMs: outputStart, outputDurationMs: outputDuration, gainDb: track.gainDb, playbackRate: track.playbackRate, locked: track.locked,
      ));
    }

    final totalDuration = plannedTracks.fold<int>(0, (end, track) => track.outputEndMs > end ? track.outputEndMs : end);
    final target = project.settings.targetDurationMs;
    if (target != null && totalDuration > 0 && (totalDuration - target).abs() > 1000) {
      issues.add(MixPlanIssue(code: 'target_duration_mismatch', message: 'Compiled duration differs from target by ' + (totalDuration - target).abs().toString() + ' ms; no tracks were silently trimmed or stretched.', severity: MixPlanIssueSeverity.warning));
    }
    return MixExecutionPlan(
      projectId: project.id, projectRevision: project.revision, rendererVersion: project.rendererVersion,
      sampleRate: project.settings.sampleRate, channels: project.settings.channels, bitrateKbps: project.settings.bitrateKbps,
      tracks: List.unmodifiable(plannedTracks), transitions: List.unmodifiable(plannedTransitions),
      automation: List.unmodifiable(project.automation), issues: List.unmodifiable(issues),
      settings: Map<String, Object?>.unmodifiable(project.settings.toJson()),
      totalDurationMs: totalDuration, targetDurationMs: target,
    );
  }

  MixProjectTransition? _transitionBetween(List<MixProjectTransition> transitions, String outgoingId, String incomingId) {
    for (final transition in transitions) {
      if (transition.outgoingTrackId == outgoingId && transition.incomingTrackId == incomingId) return transition;
    }
    return null;
  }
}
