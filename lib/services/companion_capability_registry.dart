/// Structured inventory of Companion knowledge and execution boundaries.
///
/// This catalogue is deliberately separate from model integration. A capability
/// can be documented here without being exposed as an executable model tool.
enum CompanionCapabilityStatus {
  implemented,
  partiallyImplemented,
  planned,
  unsupported,
  excluded,
}

enum CompanionCapabilityRisk {
  readOnly,
  reversible,
  persistent,
  destructive,
  external,
}

enum CompanionConfirmation {
  none,
  beforeExecution,
  explicitStrong,
}

class CompanionCapability {
  final String id;
  final String domain;
  final String name;
  final String description;
  final CompanionCapabilityStatus status;
  final CompanionCapabilityRisk risk;
  final CompanionConfirmation confirmation;
  final bool availableOffline;
  final bool legacyLocalAction;
  final bool modelCallable;
  final String evidence;

  const CompanionCapability({
    required this.id,
    required this.domain,
    required this.name,
    required this.description,
    required this.status,
    required this.risk,
    required this.confirmation,
    required this.availableOffline,
    required this.legacyLocalAction,
    required this.modelCallable,
    required this.evidence,
  });
}

class CompanionCapabilityRegistry {
  CompanionCapabilityRegistry._();

  /// Reviewed inventory. Planned entries are knowledge-only and must not be
  /// presented as implemented app operations.
  static const List<CompanionCapability> all = [
    CompanionCapability(
      id: 'companion.explain_session',
      domain: 'listening_intelligence',
      name: 'Explain listening session',
      description: 'Summarize the current local listening session when evidence exists.',
      status: CompanionCapabilityStatus.implemented,
      risk: CompanionCapabilityRisk.readOnly,
      confirmation: CompanionConfirmation.none,
      availableOffline: true,
      legacyLocalAction: true,
      modelCallable: false,
      evidence: 'IntelligenceProvider.sessionSummary',
    ),
    CompanionCapability(
      id: 'playback.play_similar_tracks',
      domain: 'playback_and_queue',
      name: 'Play similar tracks',
      description: 'Start playback using the current local recommendation list.',
      status: CompanionCapabilityStatus.implemented,
      risk: CompanionCapabilityRisk.reversible,
      confirmation: CompanionConfirmation.beforeExecution,
      availableOffline: true,
      legacyLocalAction: true,
      modelCallable: false,
      evidence: 'CompanionCommandExecutor.similarToCurrent',
    ),
    CompanionCapability(
      id: 'intelligence.adjust_exploration',
      domain: 'listening_intelligence',
      name: 'Adjust exploration preference',
      description: 'Change the local exploration preference and refresh recommendations.',
      status: CompanionCapabilityStatus.implemented,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.beforeExecution,
      availableOffline: true,
      legacyLocalAction: true,
      modelCallable: false,
      evidence: 'IntelligenceSettingsStore and IntelligenceProvider',
    ),
    CompanionCapability(
      id: 'intelligence.avoid_current_artist',
      domain: 'listening_intelligence',
      name: 'Downrank current artist',
      description: 'Record negative feedback for the current track and temporarily avoid its artist.',
      status: CompanionCapabilityStatus.implemented,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.beforeExecution,
      availableOffline: true,
      legacyLocalAction: true,
      modelCallable: false,
      evidence: 'IntelligenceProvider.rateRecommendation and avoidArtist',
    ),
    CompanionCapability(
      id: 'playback.play_top_recommendation',
      domain: 'playback_and_queue',
      name: 'Play top recommendation',
      description: 'Start the highest-ranked available local recommendation.',
      status: CompanionCapabilityStatus.implemented,
      risk: CompanionCapabilityRisk.reversible,
      confirmation: CompanionConfirmation.beforeExecution,
      availableOffline: true,
      legacyLocalAction: true,
      modelCallable: false,
      evidence: 'IntelligenceProvider.recommendations and MusicProvider.playSong',
    ),
    CompanionCapability(
      id: 'library.inspect_and_search',
      domain: 'music_library_and_discovery',
      name: 'Inspect and search library',
      description: 'Explain library contents, metadata, indexing state, and supported search filters.',
      status: CompanionCapabilityStatus.partiallyImplemented,
      risk: CompanionCapabilityRisk.readOnly,
      confirmation: CompanionConfirmation.none,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'LibraryProvider and local song database; Companion read contract not yet implemented',
    ),
    CompanionCapability(
      id: 'playlists.manage',
      domain: 'favorites_and_playlists',
      name: 'Manage ordinary playlists',
      description: 'Browse or modify user playlists after PlaylistService contracts are verified.',
      status: CompanionCapabilityStatus.planned,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.explicitStrong,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'PlaylistService exists; Companion operation contracts remain unverified',
    ),
    CompanionCapability(
      id: 'sound.dsp_assistance',
      domain: 'sound_quality_and_dsp',
      name: 'Explain and assist with DSP',
      description: 'Read supported sound settings and propose bounded, confirmed changes.',
      status: CompanionCapabilityStatus.planned,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.beforeExecution,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'DSP settings, profiles, and native bridge exist; Companion facade not implemented',
    ),
    CompanionCapability(
      id: 'psychic.track_analysis',
      domain: 'psychic_acoustic_intelligence',
      name: 'Analyze a track with Psychic',
      description: 'Request and explain supported track-analysis results through a typed Psychic facade.',
      status: CompanionCapabilityStatus.planned,
      risk: CompanionCapabilityRisk.readOnly,
      confirmation: CompanionConfirmation.none,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'PsychicTrackAnalysisBridge exists; model-facing typed facade not implemented',
    ),
    CompanionCapability(
      id: 'dj.workspace_guidance',
      domain: 'dj_workspace',
      name: 'Explain DJ workspace',
      description: 'Explain verified DJ workspace controls and guide navigation without arbitrary UI actions.',
      status: CompanionCapabilityStatus.planned,
      risk: CompanionCapabilityRisk.readOnly,
      confirmation: CompanionConfirmation.none,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'DJ workspace source inventory and route catalogue still required',
    ),
    CompanionCapability(
      id: 'routines.sleep_timer',
      domain: 'sleep_timer_and_routines',
      name: 'Manage sleep timer',
      description: 'Read or change the existing sleep timer after typed contracts and policy checks are added.',
      status: CompanionCapabilityStatus.partiallyImplemented,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.beforeExecution,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'PlaybackFeaturesProvider sleep timer; Companion integration not implemented',
    ),
    CompanionCapability(
      id: 'navigation.feature_guidance',
      domain: 'navigation_and_guidance',
      name: 'Explain app features and navigation',
      description: 'Provide verified feature explanations and navigate only to registered app routes.',
      status: CompanionCapabilityStatus.planned,
      risk: CompanionCapabilityRisk.readOnly,
      confirmation: CompanionConfirmation.none,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'Validated screen and route registry not yet implemented',
    ),
    CompanionCapability(
      id: 'library.manage_favorites',
      domain: 'favorites_and_playlists',
      name: 'Manage track favorites',
      description: 'Read or toggle a track favorite using the existing library provider.',
      status: CompanionCapabilityStatus.planned,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.beforeExecution,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'LibraryProvider.addFavorite, removeFavorite, and toggleFavorite; Companion action not implemented',
    ),
    CompanionCapability(
      id: 'playlists.manage',
      domain: 'favorites_and_playlists',
      name: 'Manage ordinary playlists',
      description: 'Browse, create, rename, delete, and organize ordinary user playlists; never treat them as Intelligence mixes.',
      status: CompanionCapabilityStatus.planned,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.explicitStrong,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'PlaylistService CRUD and item-order operations are implemented; Companion operation contracts and policy are not',
    ),
    CompanionCapability(
      id: 'modes.explain_active_mode',
      domain: 'experience_modes',
      name: 'Explain active listening mode',
      description: 'Explain the active Normal, Driving, Running, Work, Podcast, Audiobook, and other registered modes, their policies, and limitations.',
      status: CompanionCapabilityStatus.partiallyImplemented,
      risk: CompanionCapabilityRisk.readOnly,
      confirmation: CompanionConfirmation.none,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'ModeProvider, ModePolicyCatalog, and ModeInteractionCatalog; Companion knowledge facade not implemented',
    ),
    CompanionCapability(
      id: 'experience.switch_workspace',
      domain: 'experience_modes',
      name: 'Switch Player or DJ workspace',
      description: 'Guide or navigate between supported Resonate workspaces through the existing transition coordinator.',
      status: CompanionCapabilityStatus.planned,
      risk: CompanionCapabilityRisk.reversible,
      confirmation: CompanionConfirmation.beforeExecution,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'ExperienceProvider and WorkspaceTransitionController; Companion route contract not implemented',
    ),
    CompanionCapability(
      id: 'system.explain_permissions',
      domain: 'app_state_privacy_and_maintenance',
      name: 'Explain app permissions',
      description: 'Read current permission status and explain why optional microphone or notification access is requested; never grant or request permission on the user’s behalf.',
      status: CompanionCapabilityStatus.partiallyImplemented,
      risk: CompanionCapabilityRisk.readOnly,
      confirmation: CompanionConfirmation.none,
      availableOffline: true,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'ResonatePermissionService.status; Companion permission explanation not implemented',
    ),
    CompanionCapability(
      id: 'mix.create',
      domain: 'excluded',
      name: 'Create or generate an Intelligence mix',
      description: 'Explicitly outside Companion scope.',
      status: CompanionCapabilityStatus.excluded,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.explicitStrong,
      availableOffline: false,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'Approved Companion scope exclusion',
    ),
    CompanionCapability(
      id: 'mix.evolve_edit_rebuild',
      domain: 'excluded',
      name: 'Evolve, edit, or rebuild an Intelligence mix',
      description: 'Explicitly outside Companion scope.',
      status: CompanionCapabilityStatus.excluded,
      risk: CompanionCapabilityRisk.persistent,
      confirmation: CompanionConfirmation.explicitStrong,
      availableOffline: false,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'Approved Companion scope exclusion',
    ),
    CompanionCapability(
      id: 'data.export',
      domain: 'excluded',
      name: 'Export user data',
      description: 'Companion must not initiate or perform exports of mixes, playlists, audio, library data, profiles, settings, backups, or other user data.',
      status: CompanionCapabilityStatus.excluded,
      risk: CompanionCapabilityRisk.external,
      confirmation: CompanionConfirmation.explicitStrong,
      availableOffline: false,
      legacyLocalAction: false,
      modelCallable: false,
      evidence: 'Approved Companion scope exclusion',
    ),
  ];

  static Iterable<CompanionCapability> get executableLegacyActions =>
      all.where((capability) => capability.legacyLocalAction);

  /// Empty until a model adapter and independent policy gate are implemented.
  static Iterable<CompanionCapability> get modelCallable =>
      all.where((capability) => capability.modelCallable);

  static Iterable<CompanionCapability> get excluded =>
      all.where((capability) => capability.status == CompanionCapabilityStatus.excluded);

  static CompanionCapability? byId(String id) {
    for (final capability in all) {
      if (capability.id == id) return capability;
    }
    return null;
  }
}
