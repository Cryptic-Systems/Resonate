import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/audio_effects_provider.dart';
import '../providers/equalizer_provider.dart';
import '../models/resonate_sound_profile.dart';
import '../models/dsp_settings.dart';
import '../services/audio_effects_bridge.dart';
import '../services/audio_output_route.dart';
import '../providers/dj_mode_provider.dart';
import '../providers/music_provider.dart';
import '../services/resonate_backup_service.dart';
import 'dsp_live_meter_policy.dart';
import 'dsp_settings_screen.dart';

/// Glass Equalizer — packed, creative, readable for everyone.
class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key});

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
  final ValueNotifier<DspLiveMeterSnapshot?> _liveMeters =
      ValueNotifier<DspLiveMeterSnapshot?>(null);
  Timer? _meterTimer;
  bool _meterPollInFlight = false;
  bool _psychicApplyInFlight = false;
  bool _psychicAutonomyEnabled = false;
  bool _psychicExperimentalOverride = false;
  DspSettings? _psychicDspSettings;
  String? _lastAutonomousSongId;
  String? _pendingAutonomousSongId;
  final ValueNotifier<bool> _psychicPlanActive = ValueNotifier<bool>(false);

  // Resonate brand accents (logo: blue / violet / pink / orange)
  static const _cBlue = Color(0xFF5B8CFF);
  static const _cViolet = Color(0xFF9B6DFF);
  static const _cPink = Color(0xFFFF6BB5);
  static const _cOrange = Color(0xFFFF8A4C);

  String _profileDescription(String name) => switch (name) {
        'Resonate Signature' => 'The smooth, balanced Resonate foundation.',
        'Resonate Warmth' => 'A little body and softness for long sessions.',
        'Resonate Clarity' => 'Bring detail and presence forward.',
        'Resonate Afterhours' => 'Gentle, relaxed listening late in the day.',
        'Resonate Pulse' => 'Rhythm with a lively, controlled lift.',
        'Resonate Deep Bass' => 'Deeper low-end weight without a huge bass shelf.',
        'Resonate Drive' => 'A steady, clear balance for the road.',
        'Resonate Focus' => 'Keep voices and detail clear at a calm level.',
        'Resonate Speaker' => 'A modest balance for small speaker playback.',
        'Resonate Vocal Presence' => 'Put vocals closer without over-brightening.',
        'Resonate Subforge' => 'Sub-bass extension, kick impact and a defined upper-mid edge.',
        'Resonate Midrange Atlas' => 'More body, vocal fundamentals and clear presence across the mids.',
        'Resonate Titan Pulse' => 'A powerful low end with forward, energetic mids.',
        'Resonate Velvet Drive' => 'Warm low-mid weight and smooth instrument body.',
        _ => 'A Resonate-crafted listening profile.',
      };

  IconData _profileIcon(String name) => switch (name) {
        'Resonate Signature' => Icons.auto_awesome_rounded,
        'Resonate Warmth' => Icons.wb_twilight_rounded,
        'Resonate Clarity' => Icons.diamond_outlined,
        'Resonate Afterhours' => Icons.nights_stay_rounded,
        'Resonate Pulse' => Icons.favorite_rounded,
        'Resonate Deep Bass' => Icons.graphic_eq_rounded,
        'Resonate Drive' => Icons.directions_car_filled_rounded,
        'Resonate Focus' => Icons.center_focus_strong_rounded,
        'Resonate Speaker' => Icons.speaker_rounded,
        'Resonate Vocal Presence' => Icons.mic_rounded,
        'Resonate Subforge' => Icons.waves_rounded,
        'Resonate Midrange Atlas' => Icons.graphic_eq_rounded,
        'Resonate Titan Pulse' => Icons.bolt_rounded,
        'Resonate Velvet Drive' => Icons.album_rounded,
        _ => Icons.graphic_eq_rounded,
      };

  Color _profileColor(String name) => switch (name) {
        'Resonate Signature' => _cBlue,
        'Resonate Warmth' => _cOrange,
        'Resonate Clarity' => const Color(0xFF57D6C2),
        'Resonate Afterhours' => _cViolet,
        'Resonate Pulse' => _cPink,
        'Resonate Deep Bass' => const Color(0xFF4D79FF),
        'Resonate Drive' => const Color(0xFFFF9A5C),
        'Resonate Focus' => const Color(0xFF70B8A5),
        'Resonate Speaker' => const Color(0xFFB38AFF),
        'Resonate Vocal Presence' => const Color(0xFFFF78A8),
        'Resonate Subforge' => const Color(0xFF4B91E8),
        'Resonate Midrange Atlas' => const Color(0xFF42B9A5),
        'Resonate Titan Pulse' => const Color(0xFFFF765F),
        'Resonate Velvet Drive' => const Color(0xFFB88A64),
        _ => _cBlue,
      };

  Widget _outputDeviceCard() {
    final route = AudioOutputRouteService.instance;
    const kinds = <int, String>{
      0: 'Automatic detection',
      1: 'Phone speaker',
      2: 'Tablet speaker',
      3: 'Laptop speaker',
      4: 'Headphones',
      5: 'Wired headphones',
      6: 'Bluetooth headphones',
      7: 'USB DAC',
      8: 'Car audio',
      9: 'Home stereo',
      10: 'Custom / other',
    };
    return AnimatedBuilder(
      animation: route,
      builder: (context, _) {
        final selected = route.manualPsychicDeviceKind ?? 0;
        final confidence = route.psychicDetectionConfidence;
        return _GlassCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.speaker_group_rounded, color: _cBlue),
                    const SizedBox(width: 8),
                    Text('Output device intelligence',
                        style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Active Android route: ${route.deviceLabel.isEmpty ? route.routeLabel : route.deviceLabel}. '
                  'This selector chooses Psychic’s acoustic device profile; it does not switch Android’s physical output.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  value: selected,
                  decoration: const InputDecoration(
                    labelText: 'Psychic acoustic profile',
                    border: OutlineInputBorder(),
                  ),
                  items: kinds.entries.map((entry) => DropdownMenuItem<int>(
                    value: entry.key,
                    child: Text(entry.value),
                  )).toList(),
                  onChanged: (value) async {
                    if (value == null) return;
                    try {
                      await route.setManualPsychicDeviceKind(value == 0 ? null : value);
                    } catch (error) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not update output profile: $error')),
                      );
                    }
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        route.manualPsychicDeviceKind == null
                            ? 'Detected: ${kinds[route.psychicDetectedDeviceKind] ?? 'Unknown'}'
                            : 'Manual override: ${kinds[route.manualPsychicDeviceKind] ?? 'Custom / other'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      route.manualPsychicDeviceKind != null
                          ? 'User selected'
                          : 'Confidence ${(confidence * 100).round()}%',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: route.manualPsychicDeviceKind == null && confidence < 0.65
                            ? Theme.of(context).colorScheme.error
                            : null,
                      ),
                    ),
                  ],
                ),
                if (route.manualPsychicDeviceKind == null && confidence < 0.65)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Detection is uncertain. Psychic will use its conservative unknown-device policy until you choose a profile.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _loadPsychicAutonomyPreference() async {
    final prefs = await SharedPreferences.getInstance();
    final settings = await DspSettings.load();
    if (!mounted) return;
    setState(() {
      _psychicAutonomyEnabled = prefs.getBool('psychic_autonomous_current_track') ?? false;
      _psychicExperimentalOverride = prefs.getBool('psychic_experimental_abstention_override') ?? false;
      _psychicDspSettings = settings;
    });
  }

  Future<void> _setPsychicAutonomy(bool enabled, BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('psychic_autonomous_current_track', enabled);
    if (!mounted) return;
    setState(() {
      _psychicAutonomyEnabled = enabled;
      _lastAutonomousSongId = null;
    });
    if (enabled) {
      await _applyPsychicPlan(context);
    }
  }

  Future<void> _setPsychicExperimentalOverride(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('psychic_experimental_abstention_override', enabled);
    if (!mounted) return;
    setState(() => _psychicExperimentalOverride = enabled);
  }

  Future<void> _updatePsychicControls(
    BuildContext context, {
    bool? autoPreampEnabled,
    bool? autoVirtualBassEnabled,
    bool? silenceHygieneEnabled,
    bool? autoBassEnabled,
    bool? autoGainEnabled,
  }) async {
    try {
      await context.read<EqualizerProvider>().updatePsychicAdaptiveControls(
        autoPreampEnabled: autoPreampEnabled,
        autoVirtualBassEnabled: autoVirtualBassEnabled,
        silenceHygieneEnabled: silenceHygieneEnabled,
        autoBassEnabled: autoBassEnabled,
        autoGainEnabled: autoGainEnabled,
      );
      final updated = await DspSettings.load();
      if (mounted) setState(() => _psychicDspSettings = updated);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Psychic control update failed: $error')),
        );
      }
    }
  }

  Future<void> _pollLiveMeters() async {
    if (_meterPollInFlight || !mounted) return;
    _meterPollInFlight = true;
    try {
      final status = await AudioEffectsBridge.getLiveDspStatus();
      if (!mounted) return;
      _liveMeters.value = DspLiveMeterSnapshot.fromNativeStatus(status);
      final activeDeckId = status?['activeDeckId']?.toString();
      final rawDecks = status?['liveMetersByDeck'];
      final activeDeck = rawDecks is Map && activeDeckId != null
          ? rawDecks[activeDeckId]
          : null;
      _psychicPlanActive.value =
          activeDeck is Map && activeDeck['adaptiveEqPlanActive'] == true;
    } catch (_) {
      if (mounted) _liveMeters.value = null;
    } finally {
      _meterPollInFlight = false;
    }
  }

  /// Autonomous mode skips the human review gate but retains structural, track,
  /// route and native DSP validation. Those checks protect identity and memory safety.
  Future<void> _applyPsychicPlan(BuildContext context) async {
    if (_psychicApplyInFlight) {
      final pendingSong = context.read<MusicProvider>().currentSong;
      if (_psychicAutonomyEnabled && pendingSong != null) {
        _pendingAutonomousSongId = pendingSong.id;
      }
      return;
    }
    final song = context.read<MusicProvider>().currentSong;
    if (song != null) _lastAutonomousSongId = song.id;
    if (song == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Start a track before applying a Psychic plan.')),
      );
      return;
    }
    setState(() => _psychicApplyInFlight = true);
    try {
      final analysisService = context.read<DjModeProvider>().analysis;
      // Force a fresh PCM scan so a replaced file cannot reuse a plan cached
      // under the same library song ID.
      await analysisService.analyzeSong(song, force: true);
      final report = await analysisService.getPsychicAnalysis(song.id);
      final rawPlan = report?['adaptiveEqPlan'];
      if (rawPlan is! Map || (rawPlan['valid'] != true && !_psychicExperimentalOverride)) {
        throw StateError('No valid Psychic adaptive-EQ plan is available for this track yet. Run track analysis first.');
      }
      final plan = Map<String, dynamic>.from(rawPlan);
      final rawGains = plan['gainsDb'];
      if (rawGains is! List || rawGains.length != 31 ||
          rawGains.any((value) => value is! num || !value.isFinite)) {
        throw StateError('The saved Psychic plan is incomplete or invalid.');
      }
      final gains = rawGains.map((value) => (value as num).toDouble()).toList();
      final confidence = (plan['confidence'] as num?)?.toDouble() ?? 0;
      final boostBudget = (plan['availableBoostBudgetDb'] as num?)?.toDouble() ?? 0;
      final planStatus = (plan['status'] as num?)?.toInt() ?? -1;
      final analysisFingerprint = plan['analysisFingerprint'];
      if (analysisFingerprint is! String || analysisFingerprint.isEmpty) {
        throw StateError('This Psychic plan has no verified audio-content revision. Re-analyze the track.');
      }
      final route = AudioOutputRouteService.instance;
      await route.start();
      final routeIdentity = route.psychicRouteIdentity;
      final deviceKind = route.psychicEffectiveDeviceKind;
      if (plan['songId'] != song.id ||
          plan['routeIdentity'] != routeIdentity ||
          plan['deviceKind'] != deviceKind) {
        throw StateError('This plan was made for a different track or output route. Re-analyze the track on the current output.');
      }
      await AudioEffectsBridge.setLiveDspOutputDeviceContext(routeIdentity, deviceKind);
      final liveStatus = await AudioEffectsBridge.getLiveDspStatus();
      final deckId = liveStatus?['activeDeckId'] as String?;
      final decks = liveStatus?['liveMetersByDeck'];
      final activeDeck = decks is Map && deckId != null ? decks[deckId] : null;
      if (!const {'A', 'B'}.contains(deckId) ||
          activeDeck is! Map || activeDeck['songId'] != song.id) {
        throw StateError('The active DSP deck is not playing the analyzed track. The plan was not applied.');
      }
      if (!mounted) return;

      // Re-check track and route identity immediately before the native write.
      final currentSong = context.read<MusicProvider>().currentSong;
      final latestStatus = await AudioEffectsBridge.getLiveDspStatus();
      final latestDecks = latestStatus?['liveMetersByDeck'];
      final latestDeck = latestDecks is Map ? latestDecks[deckId] : null;
      if (currentSong?.id != song.id ||
          route.psychicRouteIdentity != routeIdentity ||
          route.psychicEffectiveDeviceKind != deviceKind ||
          latestStatus?['activeDeckId'] != deckId ||
          latestDeck is! Map || latestDeck['songId'] != song.id) {
        throw StateError('Playback or output changed during analysis. Psychic will retry on the next track event.');
      }
      final psychicPreferences = await SharedPreferences.getInstance();
      final transitionMs = (psychicPreferences.getDouble('psychic_adaptive_eq_transition_ms') ?? 25.0)
          .clamp(5.0, 250.0)
          .toDouble();
      final result = await AudioEffectsBridge.setLiveDspDeckAdaptiveEqPlan(
        deckId: deckId!,
        songId: song.id,
        gainsDb: gains,
        confidence: confidence,
        status: planStatus,
        routeIdentity: routeIdentity,
        deviceKind: deviceKind,
        transitionMs: transitionMs,
        allowExperimentalStatus: _psychicExperimentalOverride,
      );
      if (result['ok'] != true) {
        throw StateError('Psychic plan was rejected: ${result['reason'] ?? 'native validation failed'}.');
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Psychic adaptive EQ applied to deck $deckId.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Bad state: ', ''))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _psychicApplyInFlight = false);
        final pendingId = _pendingAutonomousSongId;
        _pendingAutonomousSongId = null;
        final currentId = context.read<MusicProvider>().currentSong?.id;
        if (_psychicAutonomyEnabled && pendingId != null && pendingId == currentId) {
          _lastAutonomousSongId = pendingId;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _psychicAutonomyEnabled) {
              unawaited(_applyPsychicPlan(context));
            }
          });
        }
      }
    }
  }

  Future<void> _disablePsychicAdaptiveEq(BuildContext context) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Disable Psychic adaptive EQ?'),
        content: const Text(
          'This clears Psychic adaptive EQ plans from both playback decks. '
          'Your manual Equalizer and DJ EQ settings remain unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep enabled'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Disable adaptive EQ'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    final cleared = await AudioEffectsBridge.clearLiveDspAdaptiveEqPlans();
    if (!mounted) return;
    if (!cleared) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Psychic could not confirm that adaptive EQ was cleared.')),
      );
      return;
    }
    await _pollLiveMeters();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Psychic adaptive EQ cleared from both decks.')),
    );
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadPsychicAutonomyPreference());
    unawaited(AudioOutputRouteService.instance.start());
    _pollLiveMeters();
    _meterTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _pollLiveMeters(),
    );
  }

  @override
  void dispose() {
    _meterTimer?.cancel();
    _liveMeters.dispose();
    _psychicPlanActive.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Equalizer'),
        actions: [
          IconButton(
            tooltip: 'DSP engine settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DspSettingsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'How to use',
            icon: const Icon(Icons.help_outline_rounded),
            onPressed: () => _showHelp(context),
          ),
          PopupMenuButton<String>(
            tooltip: 'Sound profile backup',
            icon: const Icon(Icons.import_export_rounded),
            onSelected: (action) {
              if (action == 'export') {
                _exportSoundProfiles(context);
              } else if (action == 'import') {
                _importSoundProfiles(context);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'export',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.save_alt_rounded),
                  title: Text('Export EQ settings JSON'),
                ),
              ),
              PopupMenuItem(
                value: 'import',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.file_open_rounded),
                  title: Text('Import EQ settings JSON'),
                ),
              ),
            ],
          ),
          IconButton(
            tooltip: 'Save custom profile',
            icon: const Icon(Icons.bookmark_add_outlined),
            onPressed: () => _saveCustom(context),
          ),
        ],
      ),
      body: Stack(
        children: [
          // Soft brand wash
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          const Color(0xFF0E0B18),
                          _cViolet.withValues(alpha: 0.18),
                          _cBlue.withValues(alpha: 0.12),
                          const Color(0xFF0A0A12),
                        ]
                      : [
                          scheme.surface,
                          _cBlue.withValues(alpha: 0.08),
                          _cPink.withValues(alpha: 0.06),
                          scheme.surface,
                        ],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Consumer<EqualizerProvider>(
              builder: (context, eq, _) {
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  children: [
                    ValueListenableBuilder<DspLiveMeterSnapshot?>(
                      valueListenable: _liveMeters,
                      builder: (context, snapshot, _) =>
                          _LiveDspMeterPanel(snapshot: snapshot),
                    ),
                    const SizedBox(height: 12),
                    _outputDeviceCard(),
                    const SizedBox(height: 12),
                    Consumer<MusicProvider>(
                      builder: (context, music, _) {
                        final song = music.currentSong;
                        if (_psychicAutonomyEnabled &&
                            song != null &&
                            _lastAutonomousSongId != song.id) {
                          _lastAutonomousSongId = song.id;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && _psychicAutonomyEnabled) {
                              unawaited(_applyPsychicPlan(context));
                            }
                          });
                        }
                        return _GlassCard(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.auto_awesome_rounded, color: _cViolet),
                                    const SizedBox(width: 8),
                                    Text('Psychic adaptive EQ',
                                      style: Theme.of(context).textTheme.titleMedium),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  song == null
                                      ? 'Start a track to review its measured adaptive-EQ plan.'
                                      : 'Autonomous mode lets Psychic generate and apply each current-track 31-band plan without a confirmation dialog. Manual DJ EQ remains separate.',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 8),
                                SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Autonomous current-track plan'),
                                  subtitle: Text(_psychicAutonomyEnabled
                                      ? 'Enabled: Psychic will analyze and apply plans as tracks change.'
                                      : 'Off. Enable to let Psychic analyze and apply plans automatically.'),
                                  value: _psychicAutonomyEnabled,
                                  onChanged: _psychicApplyInFlight
                                      ? null
                                      : (enabled) {
                                          if (enabled) {
                                            _setPsychicAutonomy(true, context);
                                          } else {
                                            _setPsychicAutonomy(false, context);
                                            _disablePsychicAdaptiveEq(context);
                                          }
                                        },
                                ),
                                SwitchListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Apply abstaining plans (experimental)'),
                                  subtitle: const Text('Allows finite low-confidence or planner-abstained EQ plans to reach playback. Engine range and track/route identity checks remain active.'),
                                  value: _psychicExperimentalOverride,
                                  onChanged: _setPsychicExperimentalOverride,
                                ),
                                ExpansionTile(
                                  tilePadding: EdgeInsets.zero,
                                  childrenPadding: const EdgeInsets.only(left: 8, right: 8, bottom: 8),
                                  title: const Text('Autonomous DSP controls'),
                                  subtitle: const Text('Live engine controls · independently switchable'),
                                  children: [
                                    if (_psychicDspSettings case final settings?) ...[
                                      SwitchListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('Automatic bass dynamics'),
                                        subtitle: const Text('Native bass shelf adaptation; bounded by engine headroom.'),
                                        value: settings.autoBassEnabled,
                                        onChanged: (v) => _updatePsychicControls(context, autoBassEnabled: v),
                                      ),
                                      SwitchListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('Automatic loudness dynamics'),
                                        subtitle: const Text('Native short-term RMS gain adaptation.'),
                                        value: settings.autoGainEnabled,
                                        onChanged: (v) => _updatePsychicControls(context, autoGainEnabled: v),
                                      ),
                                      SwitchListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('Adaptive preamp'),
                                        subtitle: const Text('Native track/headroom-aware preamp control.'),
                                        value: settings.autoPreampEnabled,
                                        onChanged: (v) => _updatePsychicControls(context, autoPreampEnabled: v),
                                      ),
                                      SwitchListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('Adaptive virtual bass'),
                                        subtitle: const Text('Native virtual-bass target adaptation.'),
                                        value: settings.autoVirtualBassEnabled,
                                        onChanged: (v) => _updatePsychicControls(context, autoVirtualBassEnabled: v),
                                      ),
                                      SwitchListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('Silence hygiene'),
                                        subtitle: const Text('Suppresses shaped-dither residue during digital silence.'),
                                        value: settings.silenceHygieneEnabled,
                                        onChanged: (v) => _updatePsychicControls(context, silenceHygieneEnabled: v),
                                      ),
                                    ] else
                                      const Padding(
                                        padding: EdgeInsets.all(12),
                                        child: CircularProgressIndicator(),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FilledButton.tonalIcon(
                                    onPressed: song == null || _psychicApplyInFlight
                                        ? null
                                        : () => _applyPsychicPlan(context),
                                    icon: _psychicApplyInFlight
                                        ? const SizedBox(
                                            width: 16, height: 16,
                                            child: CircularProgressIndicator(strokeWidth: 2))
                                        : const Icon(Icons.auto_awesome_rounded),
                                    label: Text(_psychicApplyInFlight
                                        ? 'Psychic is analyzing…'
                                        : 'Run Psychic now'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),

                    Padding(
                      padding: const EdgeInsets.fromLTRB(2, 2, 2, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Resonate sound',
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Original profiles for a sound or a listening environment.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          _buildProfileGrid(
                            context,
                            eq,
                            eq.builtInSoundProfiles
                                .where((profile) => profile.category != 'Resonate Advanced')
                                .toList(),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Advanced sound profiles',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Full 31-band parametric shaping with tighter filter focus, automatic headroom and peak control.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          _buildProfileGrid(
                            context,
                            eq,
                            eq.advancedSoundProfiles,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),


                    // —— Custom profiles —— 
                    _GlassCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Your custom profiles',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Text(
                            'Saved profiles preserve your complete DSP configuration, not just the EQ curve.',
                            style: Theme.of(context).textTheme.bodySmall),
                          if (eq.customSoundProfiles.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final profile in eq.customSoundProfiles)
                                  FilterChip(
                                    label: Text(profile.name),
                                    selected: eq.preset == profile.name,
                                    onSelected: eq.isEnabled
                                        ? (_) => _applySoundProfile(context, profile)
                                        : null,
                                    onDeleted: () => eq.deleteCustomPreset(profile.name),
                                    deleteIcon: const Icon(Icons.close, size: 16),
                                  ),
                              ],
                            ),
                          ] else ...[
                            const SizedBox(height: 10),
                            const Text(
                              'No custom profiles yet. Choose a sound profile and use the bookmark icon to save a personal variation.'),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    const SizedBox(height: 20),
                    Text(
                      'Live native DSP readings. Resonate sound profiles, shaped for your listening.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.65),
                          ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _exportSoundProfiles(BuildContext context) async {
    try {
      final json = await ResonateBackupService.exportEqualizerJson();
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Export Resonate EQ settings',
        fileName: 'resonate-equalizer-settings.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: Uint8List.fromList(utf8.encode(json)),
      );
      if (!context.mounted || saved == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Complete EQ and DSP settings exported as JSON.')),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Bad state: ', ''))),
      );
    }
  }

  Future<void> _importSoundProfiles(BuildContext context) async {
    try {
      final selection = await FilePicker.platform.pickFiles(
        dialogTitle: 'Select Resonate EQ/DSP settings',
        type: FileType.custom,
        allowedExtensions: ['json'],
        allowMultiple: false,
        withData: true,
      );
      if (!context.mounted || selection == null || selection.files.isEmpty) return;

      final file = selection.files.single;
      if (file.size <= 0 || file.size > 2 * 1024 * 1024) {
        throw const FormatException(
          'Choose a non-empty EQ/DSP JSON file smaller than 2 MB.',
        );
      }
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException(
          'Android could not read that file. Choose a JSON file from the document picker.',
        );
      }
      final decodedSource = utf8.decode(bytes, allowMalformed: false);
      final source = decodedSource.startsWith('\uFEFF')
          ? decodedSource.substring(1)
          : decodedSource;

      unawaited(showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                CircularProgressIndicator(),
                SizedBox(width: 18),
                Expanded(
                  child: Text(
                    'Validating the selected file, saving your profiles and applying DSP settings…',
                  ),
                ),
              ],
            ),
          ),
        ),
      ));
      try {
        final bundle = await ResonateBackupService.importEqualizerJson(source);
        final equalizer = context.read<EqualizerProvider>();
        final presets = bundle['customPresets'] as List;
        final profiles = bundle['customSoundProfiles'] as List<ResonateSoundProfile>;
        var importedPresets = 0;
        var importedProfiles = 0;

        if (presets.isNotEmpty) {
          importedPresets = await equalizer.importPresetsJson(jsonEncode({
            'format': 'resonate-eq-presets',
            'version': 1,
            'presets': presets,
          }));
        }
        if (profiles.isNotEmpty) {
          importedProfiles = await equalizer.importSoundProfilesJson(jsonEncode({
            'format': 'resonate-sound-profiles',
            'version': 1,
            'profiles': profiles.map((profile) => profile.toJson()).toList(),
          }));
        }

        await DspSettings.save(bundle['dsp'] as DspSettings);
        await equalizer.reloadFromSavedSettings();
        await context.read<AudioEffectsProvider>().reloadFromSavedSettings();
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'EQ/DSP settings imported from ${file.name}. Added $importedPresets preset(s) and $importedProfiles sound profile(s).',
            ),
          ),
        );
      } finally {
        if (context.mounted) {
          Navigator.of(context, rootNavigator: true).pop();
        }
      }
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not import EQ/DSP settings: $error')),
      );
    }
  }

  void _showHelp(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'How to use the Equalizer',
                style: Theme.of(ctx)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              const _HelpStep(
                n: '1',
                title: 'Start with Resonate sound',
                body:
                    'Choose a Resonate sound profile. The live panel above reports measured DSP output separately for each active deck.',
              ),
              const _HelpStep(
                n: '2',
                title: 'Create your sound',
                body:
                    'Choose a profile that matches your listening environment, then save a personal variation with the bookmark button.',
              ),
              const _HelpStep(
                n: '3',
                title: 'Understand your meters',
                body:
                    'The live signal dials show measured input peak, post-EQ peak and short-term RMS. The supporting readouts show native headroom, limiter reduction and applied adaptive gains.',
              ),
              const _HelpStep(
                n: '4',
                title: 'Save your profile',
                body:
                    'Use the bookmark icon to save a named custom sound profile.',
              ),
              const SizedBox(height: 8),
              Text(
                'Engine',
                style: Theme.of(ctx)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                'Resonate uses its own DSP Engine to shape audio while you listen. '
                'The panel only displays readings supplied by the native engine. '
                'When playback is idle, it waits rather than showing fabricated zero values.',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileGrid(
    BuildContext context,
    EqualizerProvider eq,
    List<ResonateSoundProfile> profiles,
  ) {
    return SizedBox(
      height: 326,
      child: GridView.builder(
        scrollDirection: Axis.horizontal,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisExtent: 174,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
        ),
        itemCount: profiles.length,
        itemBuilder: (context, index) {
          final profile = profiles[index];
          final accent = _profileColor(profile.name);
          final selected = eq.preset == profile.name;
          return Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: eq.isEnabled
                  ? () => _applySoundProfile(context, profile)
                  : null,
              child: Ink(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accent.withValues(alpha: selected ? 0.34 : 0.20),
                      Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
                    ],
                  ),
                  border: Border.all(
                    color: selected ? accent : accent.withValues(alpha: 0.38),
                    width: selected ? 1.8 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.20),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(_profileIcon(profile.name), color: accent, size: 20),
                        ),
                        const Spacer(),
                        if (selected)
                          Icon(Icons.check_circle_rounded, color: accent, size: 20),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      profile.name.replaceFirst('Resonate ', ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _profileDescription(profile.name),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _applySoundProfile(
    BuildContext context,
    ResonateSoundProfile profile,
  ) async {
    try {
      // Update session-bound effects first, then publish the complete sticky
      // DSP snapshot so both current and future A/B decks inherit it.
      await context.read<AudioEffectsProvider>().applySoundProfileSettings(profile.settings);
      await context.read<EqualizerProvider>().applySoundProfile(profile);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Applied sound: ${profile.name}')),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not apply sound profile: $error')),
      );
    }
  }

  Future<void> _saveCustom(BuildContext context) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save custom profile'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Name',
            hintText: 'My mix',
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    final eq = context.read<EqualizerProvider>();
    final savedName = await eq.saveCustomPreset(name);
    if (savedName != null) {
      await eq.saveCustomSoundProfile(savedName);
    }
    if (!context.mounted || savedName == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Saved “$savedName”')),
    );
  }
}

// —— Glass shell ——

class _GlassCard extends StatelessWidget {
  const _GlassCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: (isDark ? Colors.white : scheme.surface)
                .withValues(alpha: isDark ? 0.08 : 0.55),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.06),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: child,
          ),
        ),
      ),
    );
  }
}


class _LiveDspMeterPanel extends StatelessWidget {
  const _LiveDspMeterPanel({required this.snapshot});

  final DspLiveMeterSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final currentSnapshot = snapshot;
    final decks = currentSnapshot == null
        ? <DspDeckMeterReading>[]
        : currentSnapshot.decks.values.toList()
          ..sort((a, b) => a.deckId.compareTo(b.deckId));
    return _GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  gradient: const LinearGradient(
                    colors: [_EqualizerScreenState._cBlue, _EqualizerScreenState._cViolet],
                  ),
                ),
                child: const Icon(Icons.multitrack_audio_rounded,
                    color: Colors.white, size: 21),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('LIVE DSP SIGNAL',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w900, letterSpacing: 0.7)),
                    Text('Native measurements · independent deck telemetry',
                      style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              const _Badge(label: 'REAL-TIME', color: Color(0xFF3DDC97)),
            ],
          ),
          const SizedBox(height: 16),
          if (decks.isEmpty)
            const _NoLiveDspSignal()
          else
            for (var i = 0; i < decks.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              _DeckSignalInstrument(
                reading: decks[i],
                isActive: currentSnapshot?.activeDeckId == decks[i].deckId,
              ),
            ],
        ],
      ),
    );
  }
}

class _NoLiveDspSignal extends StatelessWidget {
  const _NoLiveDspSignal();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.48),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        children: [
          Icon(Icons.sensors_off_rounded, size: 28, color: color),
          const SizedBox(height: 8),
          Text('Waiting for live DSP readings',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Start playback to populate the instruments. No readings are fabricated while the native engine is idle.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _DeckSignalInstrument extends StatelessWidget {
  const _DeckSignalInstrument({
    required this.reading,
    required this.isActive,
  });

  final DspDeckMeterReading reading;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    final accent = reading.deckId == 'A'
        ? const Color(0xFF5B8CFF)
        : const Color(0xFFFF6BB5);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 13),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(17),
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.58),
        border: Border.all(
          color: accent.withValues(alpha: isActive ? 0.78 : 0.30),
          width: isActive ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isActive ? const Color(0xFF3DDC97) : accent,
                  boxShadow: [
                    BoxShadow(
                      color: (isActive ? const Color(0xFF3DDC97) : accent)
                          .withValues(alpha: 0.45),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text('DECK ${reading.deckId}',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w900, letterSpacing: 1.0)),
              const Spacer(),
              Text(isActive ? 'NATIVE ACTIVE DECK' : 'LIVE ENGINE',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: isActive ? const Color(0xFF3DDC97) : accent,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.45)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _SignalDial(
                label: 'INPUT PEAK',
                valueDb: reading.inputPeakDb,
                color: accent,
              ),
              _SignalDial(
                label: 'POST EQ',
                valueDb: reading.postEqPeakDb,
                color: const Color(0xFF9B6DFF),
              ),
              _SignalDial(
                label: 'SHORT RMS',
                valueDb: reading.shortTermRmsDb,
                color: const Color(0xFFFF8A4C),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _MeterReadout(label: 'TRUE PEAK', value: _db(reading.inputTruePeakDb)),
              _MeterReadout(label: 'HEADROOM', value: _signedDb(reading.headroomDb)),
              _MeterReadout(label: 'LIMITER GR', value: _db(reading.limiterGrDb)),
              _MeterReadout(label: 'AUTO BASS', value: _signedDb(reading.autoBassAppliedDb)),
              _MeterReadout(label: 'AUTO GAIN', value: _signedDb(reading.autoGainAppliedDb)),
              _MeterReadout(label: 'AUTO PREAMP', value: _signedDb(reading.autoPreampAppliedDb)),
              _MeterReadout(
                label: 'VIRTUAL BASS',
                value: reading.autoVirtualBassApplied == null
                    ? null
                    : '${(reading.autoVirtualBassApplied! * 100).toStringAsFixed(0)}%',
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String? _db(double? value) =>
      value == null ? null : '${value.toStringAsFixed(1)} dB';

  static String? _signedDb(double? value) {
    if (value == null) return null;
    final prefix = value > 0 ? '+' : '';
    return '$prefix${value.toStringAsFixed(1)} dB';
  }
}

class _SignalDial extends StatelessWidget {
  const _SignalDial({
    required this.label,
    required this.valueDb,
    required this.color,
  });

  final String label;
  final double? valueDb;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final progress = valueDb == null
        ? 0.0
        : DspLiveMeterSnapshot.normalizeDbfs(valueDb!);
    return Expanded(
      child: Column(
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: progress),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            builder: (context, animated, _) => SizedBox(
              width: 76,
              height: 76,
              child: CustomPaint(
                painter: _SignalDialPainter(
                  progress: valueDb == null ? null : animated,
                  color: color,
                ),
                child: Center(
                  child: Icon(
                    Icons.graphic_eq_rounded,
                    size: 21,
                    color: valueDb == null
                        ? Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.55)
                        : color,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(label,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w800, letterSpacing: 0.25)),
          const SizedBox(height: 2),
          Text(
            valueDb == null ? '—' : '${valueDb!.toStringAsFixed(1)} dBFS',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w900,
              color: valueDb == null
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _SignalDialPainter extends CustomPainter {
  const _SignalDialPainter({required this.progress, required this.color});

  final double? progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 6;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const start = math.pi * 0.75;
    const sweep = math.pi * 1.5;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: 0.16);
    canvas.drawArc(rect, start, sweep, false, track);
    if (progress == null) return;

    final value = progress!.clamp(0.0, 1.0).toDouble();
    final active = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: start,
        endAngle: start + sweep,
        colors: [color.withValues(alpha: 0.35), color, Colors.white.withValues(alpha: 0.92)],
      ).createShader(rect);
    canvas.drawArc(rect, start, sweep * value, false, active);
    final angle = start + sweep * value;
    final point = Offset(
      center.dx + math.cos(angle) * radius,
      center.dy + math.sin(angle) * radius,
    );
    canvas.drawCircle(point, 4.2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SignalDialPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

class _MeterReadout extends StatelessWidget {
  const _MeterReadout({required this.label, required this.value});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 88),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.62),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w800, letterSpacing: 0.3)),
          const SizedBox(height: 2),
          Text(value ?? '—',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w900,
              fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: color.withValues(alpha: 0.15),
        border: Border.all(color: color.withValues(alpha: 0.42)),
      ),
      child: Text(label, style: TextStyle(
        color: color, fontWeight: FontWeight.w900, fontSize: 10,
        letterSpacing: 0.5)),
    );
  }
}

class _HelpStep extends StatelessWidget {
  const _HelpStep(
      {required this.n, required this.title, required this.body});
  final String n;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
            child: Text(n,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 12)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(body),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

