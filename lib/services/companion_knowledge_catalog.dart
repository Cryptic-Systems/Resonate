/// Offline, source-reviewed knowledge about Resonate's user-facing features.
///
/// This catalogue is informational only. It does not grant execution authority.
/// Only typed capabilities registered separately may ever mutate app state.
enum CompanionKnowledgeAvailability {
  available,
  limited,
  informationalOnly,
  excludedFromCompanion,
}

class CompanionKnowledgeEntry {
  final String id;
  final String domain;
  final String title;
  final String summary;
  final List<String> keywords;
  final String? screen;
  final CompanionKnowledgeAvailability availability;
  final String limitations;
  final String sourceEvidence;

  const CompanionKnowledgeEntry({
    required this.id,
    required this.domain,
    required this.title,
    required this.summary,
    required this.keywords,
    required this.screen,
    required this.availability,
    required this.limitations,
    required this.sourceEvidence,
  });
}

class CompanionKnowledgeCatalog {
  CompanionKnowledgeCatalog._();

  static const List<CompanionKnowledgeEntry> entries = [
    CompanionKnowledgeEntry(
      id: 'library.overview',
      domain: 'music_library',
      title: 'Music library',
      summary: 'Browse locally indexed audio, inspect track metadata, and understand library scan and visibility state.',
      keywords: ['library', 'music', 'songs', 'tracks', 'scan', 'index', 'storage', 'folders'],
      screen: 'Library',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'A scan can require Android media access. Companion must not trigger a scan or permission prompt as a side effect of answering.',
      sourceEvidence: 'LibraryProvider, LibraryManagementScreen, library scan services',
    ),
    CompanionKnowledgeEntry(
      id: 'library.favorites',
      domain: 'music_library',
      title: 'Favorites and liked songs',
      summary: 'Mark tracks as favorites and browse the liked-songs collection.',
      keywords: ['favorite', 'favourite', 'like', 'liked', 'heart', 'save song'],
      screen: 'Liked Songs',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Favorite mutation exists in LibraryProvider; Companion has no reviewed model-facing executor yet.',
      sourceEvidence: 'LibraryProvider.addFavorite, removeFavorite, toggleFavorite; LikedSongsScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'library.playlists',
      domain: 'music_library',
      title: 'Ordinary playlists',
      summary: 'Create, browse, rename, delete, and organize user playlists, including adding, removing, and reordering tracks.',
      keywords: ['playlist', 'playlists', 'organize', 'rename', 'delete playlist', 'add songs'],
      screen: 'Playlists',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'PlaylistService implements these operations, but Companion does not yet expose typed playlist actions. Never confuse playlists with Intelligence mixes.',
      sourceEvidence: 'PlaylistService and PlaylistProvider',
    ),
    CompanionKnowledgeEntry(
      id: 'library.artist_album',
      domain: 'music_library',
      title: 'Artist and album views',
      summary: 'Open artist and album collections and inspect their locally available tracks.',
      keywords: ['artist', 'album', 'discography', 'artist page', 'album page'],
      screen: 'Artist / Album',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'Only information present in the local library can be assumed; do not invent missing discography or metadata.',
      sourceEvidence: 'ArtistScreen and AlbumScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'library.history',
      domain: 'music_library',
      title: 'Listening history',
      summary: 'Review recorded listening activity and use it as evidence for personal listening insights.',
      keywords: ['history', 'recently played', 'listening history', 'played before', 'activity'],
      screen: 'Listening History',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'History is personal local evidence, not a global popularity ranking.',
      sourceEvidence: 'ListeningHistoryProvider and ListeningHistoryScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'discovery.recommendations',
      domain: 'discovery_and_intelligence',
      title: 'Music discovery',
      summary: 'Explore locally available recommendations and discovery options informed by listening context.',
      keywords: ['discover', 'discovery', 'recommend', 'recommendations', 'new music', 'similar songs'],
      screen: 'Discovery',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Recommendations must be grounded in available local tracks and explain evidence or uncertainty.',
      sourceEvidence: 'DiscoveryScreen, IntelligenceProvider, recommendation services',
    ),
    CompanionKnowledgeEntry(
      id: 'playback.player',
      domain: 'playback',
      title: 'Player and playback',
      summary: 'Play, pause, seek, change tracks, and inspect current playback through the Player experience.',
      keywords: ['player', 'play', 'pause', 'resume', 'seek', 'next song', 'previous song', 'track'],
      screen: 'Player',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Legacy Companion has a small set of playback-related commands. New model actions require typed contracts, mode checks, and confirmation policy.',
      sourceEvidence: 'MusicProvider, Media3 transport, PlayerScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'playback.queue',
      domain: 'playback',
      title: 'Playback queue',
      summary: 'Inspect and manage the current playback queue and understand the source of queued recommendations.',
      keywords: ['queue', 'up next', 'queued', 'reorder queue', 'remove from queue'],
      screen: 'Queue',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Do not silently replace or reorder the queue. Queue mutation contracts are not yet exposed to model-driven Companion.',
      sourceEvidence: 'MusicProvider and QueueScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'playback.settings',
      domain: 'playback',
      title: 'Playback settings',
      summary: 'Configure playback behavior and supported playback preferences.',
      keywords: ['playback settings', 'repeat', 'shuffle', 'gapless', 'playback behavior'],
      screen: 'Playback Settings',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Explain verified settings; do not infer unsupported behavior or change persistent preferences without confirmation.',
      sourceEvidence: 'PlaybackSettingsScreen and MusicProvider',
    ),
    CompanionKnowledgeEntry(
      id: 'playback.crossfade',
      domain: 'playback',
      title: 'Crossfade and repeat-one behavior',
      summary: 'Configure track handoff and crossfade behavior, including the distinction between same-track two-engine handoff and single-engine looping.',
      keywords: ['crossfade', 'fade', 'repeat one', 'repeat-one', 'transition between songs'],
      screen: 'Crossfade',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Actual behavior depends on the selected playback configuration and available playback engines.',
      sourceEvidence: 'CrossfadeScreen and CrossfadeProvider',
    ),
    CompanionKnowledgeEntry(
      id: 'sound.dsp',
      domain: 'sound_and_dsp',
      title: 'DSP and sound processing',
      summary: 'Explain the digital signal processing pipeline and its supported sound controls.',
      keywords: ['dsp', 'sound', 'audio processing', 'effects', 'limiter', 'crossover', 'dvc'],
      screen: 'DSP Settings',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'DSP changes can affect audio output. Companion must use reviewed settings APIs, respect native availability, and preview/confirm persistent changes.',
      sourceEvidence: 'ResonateDspPipeline, AudioEffectsProvider, DSP settings',
    ),
    CompanionKnowledgeEntry(
      id: 'sound.equalizer',
      domain: 'sound_and_dsp',
      title: 'Equalizer',
      summary: 'Explain and configure supported equalizer bands and profiles.',
      keywords: ['equalizer', 'eq', 'bass', 'treble', 'frequency', 'bands', 'preset'],
      screen: 'Equalizer',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Never claim a setting was applied unless the provider/native result confirms it.',
      sourceEvidence: 'EqualizerProvider and EqualizerScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'sound.leveling',
      domain: 'sound_and_dsp',
      title: 'Audio leveling',
      summary: 'Explain supported loudness leveling and gain-related behavior.',
      keywords: ['leveling', 'loudness', 'volume normalization', 'rms', 'gain', 'volume'],
      screen: 'Audio Leveling',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Meters and analysis values must retain their source and confidence; do not manufacture measurements.',
      sourceEvidence: 'AudioLevelingSettingsScreen and DSP meter policy',
    ),
    CompanionKnowledgeEntry(
      id: 'sound.visualization',
      domain: 'sound_and_dsp',
      title: 'Audio visualization',
      summary: 'Explain the available playback visualizations and their presentation settings.',
      keywords: ['visualizer', 'visualization', 'spectrum', 'waveform', 'audio visual'],
      screen: 'Audio Visualization',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'Visualization is presentation; it must not be described as an acoustic measurement unless backed by an actual analysis source.',
      sourceEvidence: 'AudioVisualizationProvider and AudioVisualizationSettingsScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'sound.voice_feedback',
      domain: 'sound_and_dsp',
      title: 'Voice feedback',
      summary: 'Explain voice feedback settings and their supported playback announcements.',
      keywords: ['voice feedback', 'spoken feedback', 'announcements', 'speech'],
      screen: 'Voice Feedback',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'Voice feedback is distinct from model voice input/output and does not grant microphone access.',
      sourceEvidence: 'VoiceFeedbackSettingsScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'playback.speed_pitch',
      domain: 'playback',
      title: 'Playback speed and pitch',
      summary: 'Explain independent playback speed and pitch controls and their effect on the current playback engine.',
      keywords: ['speed', 'playback speed', 'pitch', 'tempo', 'slow down', 'faster', 'slower'],
      screen: 'Player / Playback features',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'PlaybackFeaturesProvider exposes speed and pitch setters, but Companion has no reviewed typed action. Respect supported bounds and verify the applied engine state.',
      sourceEvidence: 'PlaybackFeaturesProvider.setSpeed and setPitch',
    ),
    CompanionKnowledgeEntry(
      id: 'playback.normalization',
      domain: 'playback',
      title: 'Loudness normalization',
      summary: 'Explain per-track loudness normalization and the configurable target loudness used to reduce perceived level differences.',
      keywords: ['normalization', 'normalize', 'target loudness', 'track loudness', 'volume consistency'],
      screen: 'Playback features / Audio leveling',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Normalization changes audio gain. Do not claim a target or state was applied without provider confirmation; model-facing controls are not implemented.',
      sourceEvidence: 'PlaybackFeaturesProvider.setNormalizationEnabled and setTargetLoudness',
    ),
    CompanionKnowledgeEntry(
      id: 'playback.audio_focus',
      domain: 'playback',
      title: 'Audio focus and interruption response',
      summary: 'Explain automatic audio-focus response, pause/resume fade, and the four response levels for interruptions from other apps or system audio.',
      keywords: ['audio focus', 'interruption', 'call', 'ducking', 'auto resume', 'pause resume fade', 'focus level'],
      screen: 'Playback automation',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Android does not reliably identify every focus-loss source as a phone call. Level 4 permits automatic resume only within its configured three-minute window; never promise call-specific handling. Companion cannot change these settings yet.',
      sourceEvidence: 'AudioAutomationSettingsScreen and MusicProvider audio-focus settings',
    ),
    CompanionKnowledgeEntry(
      id: 'playback.bluetooth_controls',
      domain: 'playback',
      title: 'Bluetooth and external media controls',
      summary: 'Explain Bluetooth media-button handling, device-connect resume, device-disconnect pause, Android playback notifications, and device context.',
      keywords: ['bluetooth', 'headphones', 'media buttons', 'device connects', 'device disconnects', 'notification controls', 'external controls'],
      screen: 'Bluetooth & media controls',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Device connection and playback changes are stateful and may be controlled by Android or the connected device. Companion may explain settings but cannot toggle them or open Android settings.',
      sourceEvidence: 'BluetoothSettingsScreen and BluetoothProvider',
    ),
    CompanionKnowledgeEntry(
      id: 'dj.mode_settings',
      domain: 'dj_workspace',
      title: 'DJ Mode and automatic transition settings',
      summary: 'Explain the DJ Mode switch, beat-aware handoff, tempo matching, harmonic mix bias, maximum tempo stretch, transition SFX personality, and automatic mixing preferences.',
      keywords: ['dj mode', 'automatic mixing', 'beat aware', 'beatmatch', 'tempo match', 'harmonic mix', 'camelot', 'tempo stretch', 'transition sfx', 'sfx personality'],
      screen: 'DJ Mode / Automatic mixing',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'These settings influence live transitions and track selection. Companion must not change them or manipulate live deck controls until dedicated typed contracts, bounds, and confirmation behavior are reviewed.',
      sourceEvidence: 'DjModeSettingsScreen, DjModeProvider, DjPolicy and DjSfxSelectionPolicy',
    ),
    CompanionKnowledgeEntry(
      id: 'system.device_settings',
      domain: 'app_state_privacy_and_maintenance',
      title: 'Advanced settings and device controls',
      summary: 'Explain Advanced settings, local-only learning, learned-feedback reset, Bluetooth and media controls, and privacy/diagnostics destinations.',
      keywords: ['advanced settings', 'device controls', 'reset feedback', 'local only', 'privacy diagnostics', 'settings menu'],
      screen: 'Advanced settings',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Resetting learned feedback and changing device preferences are state-changing operations. Companion must not perform resets, toggle settings, or open Android system settings without a separately reviewed and confirmed capability.',
      sourceEvidence: 'SettingsScreen and BluetoothSettingsScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'modes.listening_modes',
      domain: 'listening_modes',
      title: 'Listening modes',
      summary: 'Explain Normal, Running, Workout, Driving, Work, Podcast, Motivation, Audiobook, and Sleep modes and their playback/interaction policies.',
      keywords: ['mode', 'modes', 'normal', 'running', 'workout', 'driving', 'work', 'podcast', 'motivation', 'audiobook', 'sleep'],
      screen: 'Mode Shelf / Experience Selector',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Mode interaction and playback policies are authoritative. Companion must never bypass them, especially while driving.',
      sourceEvidence: 'ModeProvider, ModePolicyCatalog, ModeInteractionCatalog, ModeShelfScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'intelligence.autopilot',
      domain: 'discovery_and_intelligence',
      title: 'Local Intelligence and Autopilot',
      summary: 'Explain recommendation exploration, listening intelligence, and existing Autopilot playback behavior.',
      keywords: ['intelligence', 'autopilot', 'exploration', 'familiar', 'adventurous', 'automatic playback'],
      screen: 'Intelligence Settings',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Existing Autopilot consent is not consent for a conversational model, cloud processing, prompts, or model memory.',
      sourceEvidence: 'IntelligenceProvider, AutopilotController, IntelligenceSettingsStore',
    ),
    CompanionKnowledgeEntry(
      id: 'psychic.track_analysis',
      domain: 'psychic',
      title: 'Psychic track analysis',
      summary: 'Explain available track-analysis evidence such as loudness, frequency, bass, dynamics, and confidence when returned by the analysis bridge.',
      keywords: ['psychic', 'track analysis', 'acoustic analysis', 'loudness', 'frequency bands', 'dynamics', 'crest factor'],
      screen: 'Psychic analysis surfaces',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Use only typed bridge operations and returned evidence. Psychic analysis is not permission to invoke arbitrary native methods.',
      sourceEvidence: 'PsychicTrackAnalysisBridge',
    ),
    CompanionKnowledgeEntry(
      id: 'psychic.calibration',
      domain: 'psychic',
      title: 'Psychic acoustic calibration',
      summary: 'Explain output-route suitability and supported microphone-assisted acoustic calibration.',
      keywords: ['calibration', 'microphone', 'acoustic calibration', 'output route', 'headphones'],
      screen: 'Psychic calibration surfaces',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Calibration may require optional microphone permission. Never request it without a user-initiated calibration flow.',
      sourceEvidence: 'PsychicAcousticCalibrationBridge and ResonatePermissionService',
    ),
    CompanionKnowledgeEntry(
      id: 'dj.workspace',
      domain: 'dj_workspace',
      title: 'DJ workspace',
      summary: 'Explain the DJ workspace, its decks, library, transition workflow, and performance-oriented controls.',
      keywords: ['dj', 'dj workspace', 'decks', 'deck', 'mixing', 'performance'],
      screen: 'DJ Workspace',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'DJ controls are stateful and timing-sensitive. Model actions require dedicated typed contracts and must not simulate arbitrary taps.',
      sourceEvidence: 'DjWorkspaceScreen and DJ provider/service subsystem',
    ),
    CompanionKnowledgeEntry(
      id: 'dj.console',
      domain: 'dj_workspace',
      title: 'DJ Console',
      summary: 'Explain deck transport, pitch/tempo, jog/scratch controls, waveform navigation, and manual performance controls.',
      keywords: ['dj console', 'pitch', 'tempo', 'jog', 'scratch', 'waveform', 'deck control'],
      screen: 'DJ Console',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'No model-driven scratching, pitch, jog, or live fader control until timing, bounds, and gesture contracts are independently reviewed.',
      sourceEvidence: 'DjConsoleScreen and DJ console policy/coalescer classes',
    ),
    CompanionKnowledgeEntry(
      id: 'dj.transition_studio',
      domain: 'dj_workspace',
      title: 'DJ Transition Studio',
      summary: 'Explain transition planning, track compatibility evidence, cues, and available transition controls.',
      keywords: ['transition studio', 'transition', 'mix in', 'mix out', 'cue', 'beatmatch', 'harmonic'],
      screen: 'DJ Transition Studio',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Companion can explain verified transition concepts; it must not create, evolve, edit, rebuild, or export Intelligence mixes.',
      sourceEvidence: 'DjTransitionStudioScreen and DJ transition planning services',
    ),
    CompanionKnowledgeEntry(
      id: 'dj.library',
      domain: 'dj_workspace',
      title: 'DJ Library',
      summary: 'Explain the DJ-oriented library and track-analysis information used to prepare performance selections.',
      keywords: ['dj library', 'track preparation', 'analysis profile', 'waveform', 'key', 'bpm'],
      screen: 'DJ Library',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Analysis can be incomplete or low-confidence; preserve readiness and confidence indicators.',
      sourceEvidence: 'DjLibraryScreen and DJ analysis/profile services',
    ),
    CompanionKnowledgeEntry(
      id: 'dj.mix_workflows',
      domain: 'dj_workspace',
      title: 'Existing mix workflows',
      summary: 'Explain where existing DJ mix-related screens live and distinguish those workflows from ordinary playlists.',
      keywords: ['mixes', 'my mixes', 'manual mix', 'suggestion mix', 'mix workflow'],
      screen: 'DJ mix screens',
      availability: CompanionKnowledgeAvailability.excludedFromCompanion,
      limitations: 'Explicitly excluded: Companion must not create, generate, evolve, edit, rebuild, or export mixes. Existing screens and independent engine remain untouched.',
      sourceEvidence: 'DJ mix screen inventory and approved Companion scope exclusion',
    ),
    CompanionKnowledgeEntry(
      id: 'dj.export_center',
      domain: 'dj_workspace',
      title: 'DJ Export Center',
      summary: 'Explain that the app has a separate DJ export area and where it is located.',
      keywords: ['export center', 'export mix', 'render mix', 'export audio'],
      screen: 'DJ Export Center',
      availability: CompanionKnowledgeAvailability.excludedFromCompanion,
      limitations: 'Companion cannot initiate, configure, or perform exports of mixes, audio, playlists, library data, profiles, settings, or backups.',
      sourceEvidence: 'DjExportCenterScreen and approved Companion scope exclusion',
    ),
    CompanionKnowledgeEntry(
      id: 'routines.sleep_timer',
      domain: 'playback_and_routines',
      title: 'Sleep timer',
      summary: 'Explain the existing sleep timer, including fade and pause behavior.',
      keywords: ['sleep timer', 'timer', 'stop music', 'fade out', 'pause later'],
      screen: 'Playback features',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Current timer is in-process; do not promise persistence across process death/reboot or treat it as a durable alarm scheduler.',
      sourceEvidence: 'PlaybackFeaturesProvider',
    ),
    CompanionKnowledgeEntry(
      id: 'routines.alarms',
      domain: 'playback_and_routines',
      title: 'Alarms and scheduled routines',
      summary: 'Explain the proposed future alarm/routine capability and current platform constraints.',
      keywords: ['alarm', 'wake up', 'schedule song', 'scheduled playback', 'routine'],
      screen: null,
      availability: CompanionKnowledgeAvailability.informationalOnly,
      limitations: 'A durable alarm/routine scheduler has not been verified. Never promise playback while powered off or exact timing without OS support.',
      sourceEvidence: 'Gate 0 source inventory; no durable scheduler contract verified',
    ),
    CompanionKnowledgeEntry(
      id: 'navigation.guidance',
      domain: 'navigation_and_guidance',
      title: 'Feature navigation and guidance',
      summary: 'Explain verified screens and guide users through the app using registered navigation destinations.',
      keywords: ['where', 'open', 'screen', 'settings', 'how do i', 'show me', 'navigate'],
      screen: null,
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'A validated route registry is still required; no arbitrary UI tapping or fabricated destinations.',
      sourceEvidence: 'HomeScreen, ExperienceSelectorScreen, ShellNav and screen inventory',
    ),
    CompanionKnowledgeEntry(
      id: 'system.backup_restore',
      domain: 'app_state_privacy_and_maintenance',
      title: 'Backup and restore',
      summary: 'Explain Resonate backup and restore, supported recovery choices, and the importance of validating backup compatibility.',
      keywords: ['backup', 'restore', 'recovery', 'import backup', 'data migration'],
      screen: 'Backup Settings',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: "Backup/restore changes user data and is outside Companion execution authority. Companion must not export or restore on the user's behalf.",
      sourceEvidence: 'ResonateBackupService and BackupSettingsScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'system.diagnostics',
      domain: 'app_state_privacy_and_maintenance',
      title: 'Diagnostics and troubleshooting',
      summary: 'Explain diagnostic status and guide users to supported troubleshooting information.',
      keywords: ['diagnostics', 'troubleshoot', 'logs', 'health', 'error', 'debug'],
      screen: 'Diagnostics',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'Do not expose sensitive log contents or claim a diagnosis without evidence.',
      sourceEvidence: 'ResonateDiagnostics and DiagnosticsScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'system.permissions_privacy',
      domain: 'app_state_privacy_and_maintenance',
      title: 'Permissions and privacy',
      summary: "Explain the app's permission status and the purpose of optional media, microphone, and notification access.",
      keywords: ['permission', 'privacy', 'microphone', 'notifications', 'media access', 'data'],
      screen: 'Settings',
      availability: CompanionKnowledgeAvailability.limited,
      limitations: 'Companion can explain permission requirements but cannot grant permission or trigger a permission prompt without a user-initiated flow.',
      sourceEvidence: 'ResonatePermissionService and PRIVACY_POLICY.md',
    ),
    CompanionKnowledgeEntry(
      id: 'system.appearance',
      domain: 'app_state_privacy_and_maintenance',
      title: 'Appearance and app preferences',
      summary: 'Explain appearance and general app settings.',
      keywords: ['appearance', 'theme', 'dark mode', 'light mode', 'settings'],
      screen: 'Appearance Settings',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'Persistent preference changes require a reviewed typed action and confirmation policy.',
      sourceEvidence: 'AppearanceSettingsScreen and ThemeProvider',
    ),
    CompanionKnowledgeEntry(
      id: 'system.lyrics',
      domain: 'app_state_privacy_and_maintenance',
      title: 'Lyrics',
      summary: 'Explain the lyrics screen and its relationship to the current track.',
      keywords: ['lyrics', 'words', 'song text'],
      screen: 'Lyrics',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'Do not invent lyrics or claim availability when the source has none.',
      sourceEvidence: 'LyricsScreen',
    ),
    CompanionKnowledgeEntry(
      id: 'system.notifications',
      domain: 'app_state_privacy_and_maintenance',
      title: 'Notification center',
      summary: 'Explain the notification center and supported app notifications.',
      keywords: ['notifications', 'notification center', 'alerts'],
      screen: 'Notification Center',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'Notification permission and OS delivery behavior remain platform-controlled.',
      sourceEvidence: 'NotificationCenterScreen and TaskNotificationService',
    ),
    CompanionKnowledgeEntry(
      id: 'system.about',
      domain: 'app_state_privacy_and_maintenance',
      title: 'About Resonate',
      summary: 'Explain app information and available about/help details.',
      keywords: ['about', 'version', 'app info', 'help'],
      screen: 'About',
      availability: CompanionKnowledgeAvailability.available,
      limitations: 'Version and build details must be read from current app metadata.',
      sourceEvidence: 'AboutScreen',
    ),
  ];

  /// Search is deliberately read-only. Returned entries never imply permission
  /// to execute the described feature.
  static List<CompanionKnowledgeEntry> search(
    String query, {
    int limit = 6,
  }) {
    if (limit <= 0 || query.trim().isEmpty) return const [];

    final normalized = query.toLowerCase();
    final terms = normalized
        .split(RegExp(r'[^a-z0-9]+'))
        .where((term) => term.length > 1)
        .toSet();
    if (terms.isEmpty) return const [];

    final scored = <({CompanionKnowledgeEntry entry, int score, int index})>[];
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      final searchable = [
        entry.id,
        entry.domain,
        entry.title,
        entry.summary,
        ...entry.keywords,
        entry.screen ?? '',
      ].join(' ').toLowerCase();
      var score = 0;
      for (final term in terms) {
        if (entry.title.toLowerCase().contains(term)) {
          score += 4;
        } else if (entry.keywords.any((keyword) => keyword.contains(term))) {
          score += 3;
        } else if (entry.domain.contains(term) || entry.id.contains(term)) {
          score += 2;
        } else if (searchable.contains(term)) {
          score += 1;
        }
      }
      if (score > 0) scored.add((entry: entry, score: score, index: index));
    }

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.index.compareTo(b.index);
    });
    return List.unmodifiable(
      scored.take(limit).map((item) => item.entry),
    );
  }

  static CompanionKnowledgeEntry? byId(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}
