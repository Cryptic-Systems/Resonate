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
      final outgoingCue = _frames(transition.outgoingStartMs, rate);
      final incomingCue = _frames(transition.incomingStartMs, rate);

      if (outgoingCue < currentSourceStart || outgoingCue >= outgoingEnd ||
          incomingCue >= incomingEnd) {
        throw FormatException('Transition cue falls outside its track source window.');
      }

      final transitionStart = currentOutputStart + outgoingCue - currentSourceStart;
      final outgoingAvailable = outgoingEnd - outgoingCue;
      final incomingAvailable = incomingEnd - incomingCue;
      final requestedDuration = transition.durationMs > 0
          ? _frames(transition.durationMs, rate)
          : _frames(fallbackCrossfadeMs, rate);
      final overlap = requestedDuration < outgoingAvailable
          ? (requestedDuration < incomingAvailable ? requestedDuration : incomingAvailable)
          : (outgoingAvailable < incomingAvailable ? outgoingAvailable : incomingAvailable);

      if (overlap <= 0) {
        throw FormatException('Transition has no renderable overlap.');
      }

      windows.add(MixExportTransitionWindow(
        outgoingSongId: transition.outgoingSongId,
        incomingSongId: transition.incomingSongId,
        outputStartFrame: transitionStart,
        durationFrames: overlap,
        fallback: transition.fallback,
        kind: transition.kind,
      ));

      currentOutputStart = transitionStart;
      currentSourceStart = incomingCue;
      placements.add(MixExportTrackPlacement(
        songId: incoming.songId,
        outputStartFrame: currentOutputStart,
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
