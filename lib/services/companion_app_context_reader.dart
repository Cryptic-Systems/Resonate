import '../modes/providers/mode_provider.dart';
import '../providers/intelligence_provider.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/playback_features_provider.dart';
import 'companion_context_assembler.dart';

/// Read-only source contract for assembling a point-in-time app context.
abstract interface class CompanionAppContextSource {
  String? get currentTrackTitle;
  String? get currentTrackArtist;
  bool? get isPlaying;
  int? get playbackPositionSeconds;
  int? get trackDurationSeconds;
  int? get queueLength;
  String? get activeMode;
  bool? get crossfadeEnabled;
  bool? get sleepTimerActive;
  int? get sleepTimerRemainingSeconds;
  int? get librarySongCount;
  int? get favoriteCount;
  bool? get localIntelligenceEnabled;
  String? get localIntelligenceAutonomy;
}

/// Read-only adapter over the providers created by the app composition root.
///
/// This adapter never invokes provider commands, reads song identifiers or file
/// paths, and never exposes the library's individual track records.
class CompanionProviderContextSource implements CompanionAppContextSource {
  final MusicProvider music;
  final ModeProvider modes;
  final LibraryProvider library;
  final PlaybackFeaturesProvider playbackFeatures;
  final IntelligenceProvider intelligence;

  const CompanionProviderContextSource({
    required this.music,
    required this.modes,
    required this.library,
    required this.playbackFeatures,
    required this.intelligence,
  });

  @override
  String? get currentTrackTitle => music.currentSong?.title;

  @override
  String? get currentTrackArtist => music.currentSong?.artist;

  @override
  bool get isPlaying => music.isPlaying;

  @override
  int get playbackPositionSeconds => music.currentPosition.inSeconds;

  @override
  int? get trackDurationSeconds =>
      (music.currentDuration ?? music.currentSong?.duration)?.inSeconds;

  @override
  int get queueLength => music.queue.length;

  @override
  String get activeMode => modes.mode.name;

  @override
  bool get crossfadeEnabled => music.crossfadeEnabled;

  @override
  bool get sleepTimerActive => playbackFeatures.sleepTimerActive;

  @override
  int get sleepTimerRemainingSeconds => playbackFeatures.sleepRemainingSeconds;

  @override
  int? get librarySongCount =>
      library.isInitialized ? library.allSongs.length : null;

  @override
  int? get favoriteCount =>
      library.isInitialized ? library.favoriteSongs.length : null;

  @override
  bool get localIntelligenceEnabled => intelligence.isEnabled;

  @override
  String get localIntelligenceAutonomy => intelligence.autonomyLabel;
}

/// Converts provider observations into the existing consent-filtered snapshot.
///
/// Disclosure remains a separate per-request argument and defaults to off in
/// [CompanionContextSnapshot.toModelPayload].
class CompanionAppContextReader {
  final CompanionContextAssembler assembler;

  const CompanionAppContextReader({
    this.assembler = const CompanionContextAssembler(),
  });

  CompanionContextSnapshot assemble(CompanionAppContextSource source) {
    return assembler.assemble(CompanionContextInput(
      currentTrackTitle: source.currentTrackTitle,
      currentTrackArtist: source.currentTrackArtist,
      isPlaying: source.isPlaying,
      playbackPositionSeconds: source.playbackPositionSeconds,
      trackDurationSeconds: source.trackDurationSeconds,
      queueLength: source.queueLength,
      activeMode: source.activeMode,
      crossfadeEnabled: source.crossfadeEnabled,
      sleepTimerActive: source.sleepTimerActive,
      sleepTimerRemainingSeconds: source.sleepTimerRemainingSeconds,
      librarySongCount: source.librarySongCount,
      favoriteCount: source.favoriteCount,
      localIntelligenceEnabled: source.localIntelligenceEnabled,
      localIntelligenceAutonomy: source.localIntelligenceAutonomy,
    ));
  }
}
