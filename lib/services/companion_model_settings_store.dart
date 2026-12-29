import 'package:shared_preferences/shared_preferences.dart';

import 'companion_context_assembler.dart';

enum CompanionModelAutonomy { suggest, assist, autonomous }

/// Persisted controls for the optional model conversation feature.
///
/// These preferences are intentionally independent of Local Intelligence and
/// are not registered with BackupChangeTracker or Intelligence settings
/// transfer. Provider credentials and server identity are never stored here.
class CompanionModelSettings {
  final bool modelEnabled;
  final bool modelConsentGranted;
  final bool dataDisclosureApproved;
  final CompanionContextDisclosure contextDisclosure;
  final CompanionModelAutonomy autonomy;

  const CompanionModelSettings({
    required this.modelEnabled,
    required this.modelConsentGranted,
    required this.dataDisclosureApproved,
    required this.contextDisclosure,
    required this.autonomy,
  });
}

class CompanionModelSettingsStore {
  CompanionModelSettingsStore._();

  static const _enabledKey = 'companion_model_enabled_v1';
  static const _consentKey = 'companion_model_consent_v1';
  static const _dataApprovalKey = 'companion_model_data_approval_v1';
  static const _trackKey = 'companion_model_context_track_v1';
  static const _playbackKey = 'companion_model_context_playback_v1';
  static const _modeKey = 'companion_model_context_mode_v1';
  static const _audioKey = 'companion_model_context_audio_v1';
  static const _timerKey = 'companion_model_context_timer_v1';
  static const _libraryKey = 'companion_model_context_library_v1';
  static const _intelligenceKey = 'companion_model_context_intelligence_v1';
  static const _sessionKey = 'companion_model_context_session_v1';
  static const _autonomyKey = 'companion_model_autonomy_v1';

  static Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

  static Future<CompanionModelSettings> load() async {
    final prefs = await _prefs();
    final autonomyIndex = prefs.getInt(_autonomyKey) ?? 0;
    final autonomy = autonomyIndex >= 0 &&
            autonomyIndex < CompanionModelAutonomy.values.length
        ? CompanionModelAutonomy.values[autonomyIndex]
        : CompanionModelAutonomy.suggest;
    final dataApproved = prefs.getBool(_dataApprovalKey) ?? false;
    return CompanionModelSettings(
      modelEnabled: prefs.getBool(_enabledKey) ?? false,
      modelConsentGranted: prefs.getBool(_consentKey) ?? false,
      dataDisclosureApproved: dataApproved,
      contextDisclosure: CompanionContextDisclosure(
        currentTrackMetadata: dataApproved && (prefs.getBool(_trackKey) ?? false),
        playbackState: dataApproved && (prefs.getBool(_playbackKey) ?? false),
        activeMode: dataApproved && (prefs.getBool(_modeKey) ?? false),
        audioConfiguration: dataApproved && (prefs.getBool(_audioKey) ?? false),
        sleepTimerState: dataApproved && (prefs.getBool(_timerKey) ?? false),
        libraryCounts: dataApproved && (prefs.getBool(_libraryKey) ?? false),
        localIntelligenceState:
            dataApproved && (prefs.getBool(_intelligenceKey) ?? false),
        listeningSessionSummary:
            dataApproved && (prefs.getBool(_sessionKey) ?? false),
      ),
      autonomy: autonomy,
    );
  }

  static Future<void> setModelConsentGranted(bool value) async {
    final prefs = await _prefs();
    await prefs.setBool(_consentKey, value);
    if (!value) {
      await prefs.setBool(_enabledKey, false);
      await _clearDataDisclosure(prefs);
    }
  }

  static Future<void> setModelEnabled(bool value) async {
    final prefs = await _prefs();
    if (value && !(prefs.getBool(_consentKey) ?? false)) {
      throw StateError('Model consent must be granted before enabling Companion.');
    }
    await prefs.setBool(_enabledKey, value);
    if (!value) await _clearDataDisclosure(prefs);
  }

  static Future<void> setDataDisclosureApproved(bool value) async {
    final prefs = await _prefs();
    if (value && !(prefs.getBool(_consentKey) ?? false)) {
      throw StateError('Model consent must be granted before data disclosure.');
    }
    await prefs.setBool(_dataApprovalKey, value);
    if (!value) await _clearContextCategories(prefs);
  }

  static Future<void> setContextDisclosure(
    CompanionContextDisclosure disclosure,
  ) async {
    final prefs = await _prefs();
    if (!(prefs.getBool(_dataApprovalKey) ?? false)) {
      throw StateError('Context disclosure requires separate data approval.');
    }
    await prefs.setBool(_trackKey, disclosure.currentTrackMetadata);
    await prefs.setBool(_playbackKey, disclosure.playbackState);
    await prefs.setBool(_modeKey, disclosure.activeMode);
    await prefs.setBool(_audioKey, disclosure.audioConfiguration);
    await prefs.setBool(_timerKey, disclosure.sleepTimerState);
    await prefs.setBool(_libraryKey, disclosure.libraryCounts);
    await prefs.setBool(_intelligenceKey, disclosure.localIntelligenceState);
    await prefs.setBool(_sessionKey, disclosure.listeningSessionSummary);
  }

  static Future<void> setAutonomy(CompanionModelAutonomy value) async {
    final prefs = await _prefs();
    await prefs.setInt(_autonomyKey, value.index);
  }

  static Future<void> reset() async {
    final prefs = await _prefs();
    for (final key in const [
      _enabledKey,
      _consentKey,
      _dataApprovalKey,
      _trackKey,
      _playbackKey,
      _modeKey,
      _audioKey,
      _timerKey,
      _libraryKey,
      _intelligenceKey,
      _sessionKey,
      _autonomyKey,
    ]) {
      await prefs.remove(key);
    }
  }

  static Future<void> _clearDataDisclosure(SharedPreferences prefs) async {
    await prefs.setBool(_dataApprovalKey, false);
    await _clearContextCategories(prefs);
  }

  static Future<void> _clearContextCategories(SharedPreferences prefs) async {
    for (final key in const [
      _trackKey,
      _playbackKey,
      _modeKey,
      _audioKey,
      _timerKey,
      _libraryKey,
      _intelligenceKey,
      _sessionKey,
    ]) {
      await prefs.setBool(key, false);
    }
  }
}
