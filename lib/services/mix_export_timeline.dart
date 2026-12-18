import 'mix_export_manifest.dart';

/// A source track's placement in the rendered output timeline.
class MixExportTrackPlacement {
  const MixExportTrackPlacement({
    required this.songId,
    required this.outputStartFrame,
    required this.sourceStartFrame,
    required this.sourceEndFrame,
  });

  final String songId;
  final int outputStartFrame;
  final int sourceStartFrame;
  final int sourceEndFrame;

  int get outputEndFrame => outputStartFrame + sourceEndFrame - sourceStartFrame;
}

/// One overlap window between two adjacent source tracks.
class MixExportTransitionWindow {
  const MixExportTransitionWindow({
    required this.outgoingSongId,
    required this.incomingSongId,
    required this.outputStartFrame,
    required this.durationFrames,
    required this.fallback,
    required this.kind,
  });

  final String outgoingSongId;
  final String incomingSongId;
  final int outputStartFrame;
  final int durationFrames;
  final bool fallback;
  final String kind;

  int get outputEndFrame => outputStartFrame + durationFrames;
}

/// Deterministic, sample-accurate schedule consumed by the future PCM renderer.
class MixExportTimeline {
  const MixExportTimeline({
    required this.sampleRate,
    required this.tracks,
    required this.transitions,
    required this.totalFrames,
  });

  final int sampleRate;
  final List<MixExportTrackPlacement> tracks;
  final List<MixExportTransitionWindow> transitions;
  final int totalFrames;

  static const int defaultFallbackCrossfadeMs = 4000;

  factory MixExportTimeline.build(
    MixExportManifest manifest, {
    int fallbackCrossfadeMs = defaultFallbackCrossfadeMs,
  }) {
    manifest.validate();
    if (fallbackCrossfadeMs <= 0) {
      throw ArgumentError.value(
        fallbackCrossfadeMs,
        'fallbackCrossfadeMs',
        'Must be positive.',
      );
    }

    final rate = manifest.sampleRate;
    final placements = <MixExportTrackPlacement>[];
    final windows = <MixExportTransitionWindow>[];

    var currentOutputStart = 0;
    var currentSourceStart = 0;
    final first = manifest.tracks.first;
    placements.add(MixExportTrackPlacement(
      songId: first.songId,
      outputStartFrame: 0,
      sourceStartFrame: 0,
      sourceEndFrame: _frames(first.durationMs, rate),
    ));

    for (var i = 0; i < manifest.transitions.length; i++) {
      final transition = manifest.transitions[i];
      final outgoing = manifest.tracks[i];
      final incoming = manifest.tracks[i + 1];
      final outgoingEnd = _frames(outgoing.durationMs, rate);
      final incomingEnd = _frames(incoming.durationMs, rate);
      final requestedOutgoingCue = _frames(transition.outgoingStartMs, rate);
      final requestedIncomingCue = _frames(transition.incomingStartMs, rate);

      if (requestedOutgoingCue >= outgoingEnd || requestedIncomingCue >= incomingEnd) {
        throw FormatException('Transition cue falls outside its track bounds.');
      }
      if (outgoingEnd <= currentSourceStart || incomingEnd <= 0) {
        throw FormatException('Transition has no remaining source audio.');
      }

      // A middle track has two independently planned cues: the incoming cue
      // from the previous transition and this transition's outgoing cue. If
      // those overlap in reverse order, the old schedule would rewind the
      // source and fail native source-window validation. Reconcile the outgoing
      // cue forward to the current source cursor instead.
      final availableOutgoingFrames = outgoingEnd - currentSourceStart;
      final minimumOutgoingBlendFrames =
          _frames(2000, rate).clamp(1, availableOutgoingFrames).toInt();
      final latestOutgoingCue = outgoingEnd - minimumOutgoingBlendFrames;
      final outgoingCue = requestedOutgoingCue
          .clamp(currentSourceStart, latestOutgoingCue).toInt();

      // A middle track must have source material for both its incoming
      // overlap and its later outgoing transition. Reserve up to two seconds
      // after the incoming overlap, adapting for short tracks.
      final hasFollowingTransition = i < manifest.transitions.length - 1;
      final minimumBlendFrames = hasFollowingTransition
          ? _frames(2000, rate).clamp(0, incomingEnd ~/ 2).toInt()
          : 0;
      final minimumTailFrames = minimumBlendFrames;
      final latestIncomingCue = (incomingEnd - minimumBlendFrames - minimumTailFrames)
          .clamp(0, incomingEnd - 1)
          .toInt();
      final incomingCue = requestedIncomingCue.clamp(0, latestIncomingCue).toInt();

      final cueWasReconciled = outgoingCue != requestedOutgoingCue ||
          incomingCue != requestedIncomingCue;
      final transitionStart = currentOutputStart + outgoingCue - currentSourceStart;
      final outgoingAvailable = outgoingEnd - outgoingCue;
      // Do not consume the reserved tail in this transition. The next
      // transition's source cursor begins after this overlap has completed.
      final incomingAvailable = incomingEnd - incomingCue - minimumTailFrames;
      final usedFallbackDuration = transition.durationMs <= 0;
      final requestedDuration = usedFallbackDuration
          ? _frames(fallbackCrossfadeMs, rate)
          : _frames(transition.durationMs, rate);
      final overlap = requestedDuration < outgoingAvailable
          ? (requestedDuration < incomingAvailable ? requestedDuration : incomingAvailable)
          : (outgoingAvailable < incomingAvailable ? outgoingAvailable : incomingAvailable);

      if (overlap <= 0) {
        throw FormatException('Transition has no renderable overlap.');
      }

      // Any cue or duration reconciliation changes the approved candidate's
      // timing. Label it honestly as a safe fallback rather than implying its
      // full DJ transition plan was executed unchanged.
      // trigger_sfx is a valid live execution instruction, but the current
      // offline PCM renderer has no auxiliary-asset decode/mix path. Never
      // label this transition as fully executed while silently dropping it.
      final hasUnsupportedOfflineSfx =
          transition.steps.any((step) => step.action == 'trigger_sfx');
      final requiresFallback = transition.fallback ||
          hasUnsupportedOfflineSfx ||
          cueWasReconciled ||
          usedFallbackDuration ||
          overlap < requestedDuration;
      windows.add(MixExportTransitionWindow(
        outgoingSongId: transition.outgoingSongId,
        incomingSongId: transition.incomingSongId,
        outputStartFrame: transitionStart,
        durationFrames: overlap,
        fallback: requiresFallback,
        kind: requiresFallback ? 'safeCrossfade' : transition.kind,
      ));

      // The next source cursor is reached only after the complete incoming
      // overlap has been rendered, so advance both clocks by that window.
      currentOutputStart = transitionStart + overlap;
      currentSourceStart = incomingCue + overlap;
      placements.add(MixExportTrackPlacement(
        songId: incoming.songId,
        outputStartFrame: transitionStart,
        sourceStartFrame: incomingCue,
        sourceEndFrame: incomingEnd,
      ));
    }

    final totalFrames = placements.last.outputEndFrame;
    for (var i = 0; i < windows.length; i++) {
      final outgoing = placements[i];
      final incoming = placements[i + 1];
      final window = windows[i];
      if (window.outputStartFrame < outgoing.outputStartFrame ||
          window.outputEndFrame > outgoing.outputEndFrame ||
          window.outputEndFrame > incoming.outputEndFrame) {
        throw FormatException('Transition exceeds a track output window.');
      }
      if (i > 0 && window.outputStartFrame < windows[i - 1].outputEndFrame) {
        throw FormatException('Adjacent transition windows overlap.');
      }
    }

    return MixExportTimeline(
      sampleRate: rate,
      tracks: List.unmodifiable(placements),
      transitions: List.unmodifiable(windows),
      totalFrames: totalFrames,
    );
  }

  static int _frames(int milliseconds, int sampleRate) =>
      (milliseconds * sampleRate / 1000).round();
}
