import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';

import '../services/resonate_backup_service.dart';
import '../services/database_helper.dart';
import '../providers/equalizer_provider.dart';
import '../providers/audio_effects_provider.dart';
import '../providers/crossfade_provider.dart';
import '../providers/playback_features_provider.dart';
import '../providers/music_provider.dart';
import '../providers/dj_mode_provider.dart';
import '../providers/intelligence_provider.dart';
import '../providers/listening_history_provider.dart';
import '../providers/library_provider.dart';
import '../providers/playlist_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/audio_visualization_provider.dart';
import '../widgets/ask_resonate/ask_resonate_controller.dart';
import '../ui/resonate_glass.dart';


String? _safeString(SharedPreferences prefs, String key) {
  final value = prefs.get(key);
  return value is String ? value : null;
}

bool? _safeBool(SharedPreferences prefs, String key) {
  final value = prefs.get(key);
  return value is bool ? value : null;
}

class BackupSettingsScreen extends StatefulWidget {
  const BackupSettingsScreen({super.key});

  @override
  State<BackupSettingsScreen> createState() => _BackupSettingsScreenState();
}

class _BackupSettingsScreenState extends State<BackupSettingsScreen> {
  // Retain the last rendered view model across route re-entry; SAF scanning is background work.
  static Map<String, dynamic>? _viewStateCache;

  bool _loading = true;
  bool _enabled = false;
  bool _includeProgress = false;
  String? _folderName;
  DateTime? _lastBackup;
  List<Map<String, dynamic>> _snapshots = const [];
  bool _busy = false;
  String? _restoreStatus;
  bool _restoreIncludesProgress = false;
  bool _backupRunning = false;
  bool _backupRequestedAgain = false;
  bool _scanningSnapshots = false;
  bool _progressBackupSupported = false;
  bool _hasRecoveryPassphrase = false;
  String _sqliteVersion = 'unknown';
  String _destinationStatus = 'unknown';
  String _workerStatus = 'unknown';
  String? _workerStatusDetail;
  DateTime? _workerStatusAt;

  @override
  void initState() {
    super.initState();
    final cached = _viewStateCache;
    if (cached != null) {
      _enabled = cached['enabled'] == true;
      _includeProgress = cached['includeProgress'] == true;
      _folderName = cached['folderName'] as String?;
      _lastBackup = cached['lastBackup'] as DateTime?;
      _snapshots = (cached['snapshots'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => item.map((key, value) => MapEntry(key.toString(), value)))
          .toList(growable: false);
      _progressBackupSupported = cached['progressSupported'] == true;
      _hasRecoveryPassphrase = cached['hasPassphrase'] == true;
      _sqliteVersion = cached['sqliteVersion']?.toString() ?? 'unknown';
      _destinationStatus = cached['destinationStatus']?.toString() ?? 'unknown';
      _workerStatus = cached['workerStatus']?.toString() ?? 'unknown';
      _workerStatusDetail = cached['workerStatusDetail'] as String?;
      _workerStatusAt = cached['workerStatusAt'] as DateTime?;
      _loading = false;
    }
    _load();
  }

  void _rememberViewState() {
    _viewStateCache = {
      'enabled': _enabled,
      'includeProgress': _includeProgress,
      'folderName': _folderName,
      'lastBackup': _lastBackup,
      'snapshots': _snapshots.map((item) => Map<String, dynamic>.from(item)).toList(growable: false),
      'progressSupported': _progressBackupSupported,
      'hasPassphrase': _hasRecoveryPassphrase,
      'sqliteVersion': _sqliteVersion,
      'destinationStatus': _destinationStatus,
      'workerStatus': _workerStatus,
      'workerStatusDetail': _workerStatusDetail,
      'workerStatusAt': _workerStatusAt,
    };
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final hasDestination =
        (_safeString(prefs, ResonateBackupService.folderKey) ?? '').isNotEmpty;
    final destinationStatus = hasDestination ? 'checking' : 'not_selected';
    // Render cached recovery history immediately. SAF providers (especially
    // removable and cloud storage) can take seconds to enumerate.
    final snapshots = ResonateBackupService.cachedSnapshots;
    final hasPassphrase = await ResonateBackupService.getRecoveryPassphrase()
        .then((value) => value != null && value.isNotEmpty)
        .catchError((_) => false);
    final workerRaw = _safeString(prefs, 'resonate_backup_worker_status_v1');
    Map<String, dynamic>? workerStatus;
    if (workerRaw != null) {
      try {
        final decoded = jsonDecode(workerRaw);
        if (decoded is Map) workerStatus = decoded.map((key, value) => MapEntry(key.toString(), value));
      } catch (_) {
        workerStatus = null;
      }
    }
    final capabilities = await ResonateBackupService.backupCapabilities().catchError(
      (_) => <String, dynamic>{
        'sqliteVersion': 'unknown',
        'supportsProgressBackup': false,
      },
    );
    final progressSupported = capabilities['supportsProgressBackup'] == true;
    if (!mounted) return;
    setState(() {
      _enabled = _safeBool(prefs, ResonateBackupService.consentKey) ?? false;
      _includeProgress = (_safeBool(prefs, ResonateBackupService.progressConsentKey) ?? false) &&
          progressSupported;
      _folderName = _safeString(prefs, 'resonate_backup_folder_label_v1');
      final preferenceBackup = DateTime.tryParse(
        _safeString(prefs, ResonateBackupService.lastBackupKey) ?? '',
      )?.toLocal();
      final snapshotBackup = snapshots
          .map((snapshot) => snapshot['createdAt'] is num
              ? DateTime.fromMillisecondsSinceEpoch(
                  (snapshot['createdAt'] as num).toInt(),
                ).toLocal()
              : null)
          .whereType<DateTime>()
          .fold<DateTime?>(null, (latest, value) =>
              latest == null || value.isAfter(latest) ? value : latest);
      _lastBackup = preferenceBackup == null ||
              (snapshotBackup != null && snapshotBackup.isAfter(preferenceBackup))
          ? snapshotBackup
          : preferenceBackup;
      _snapshots = snapshots;
      _progressBackupSupported = progressSupported;
      _hasRecoveryPassphrase = hasPassphrase;
      _sqliteVersion = capabilities['sqliteVersion']?.toString() ?? 'unknown';
      _destinationStatus = destinationStatus;
      _workerStatus = workerStatus?['status']?.toString() ?? 'unknown';
      _workerStatusDetail = workerStatus?['detail']?.toString();
      _workerStatusAt = workerStatus?['at'] is num
          ? DateTime.fromMillisecondsSinceEpoch((workerStatus!['at'] as num).toInt()).toLocal()
          : null;
      _loading = false;
      _scanningSnapshots = hasDestination;
    });
    _rememberViewState();
    if (hasDestination) {
      // Refresh in the background without replacing the visible screen with a
      // loading page every time the user opens Backup & Restore.
      _refreshSnapshots();
    }
  }

  /// Refresh only backup metadata after an operation. Keep the existing
  /// screen and controls mounted; a completed backup should not replay the
  /// initial loading flow or reset unrelated UI state.
  Future<void> _refreshSnapshots() async {
    if (mounted) setState(() => _scanningSnapshots = true);
    try {
      final snapshots = await ResonateBackupService.listSnapshots();
      final prefs = await SharedPreferences.getInstance();
      final preferenceBackup = DateTime.tryParse(
        _safeString(prefs, ResonateBackupService.lastBackupKey) ?? '',
      )?.toLocal();
      final snapshotBackup = snapshots
          .map((snapshot) => snapshot['createdAt'] is num
              ? DateTime.fromMillisecondsSinceEpoch(
                  (snapshot['createdAt'] as num).toInt(),
                ).toLocal()
              : null)
          .whereType<DateTime>()
          .fold<DateTime?>(null, (latest, value) =>
              latest == null || value.isAfter(latest) ? value : latest);
      if (!mounted) return;
      setState(() {
        _snapshots = snapshots;
        _lastBackup = preferenceBackup == null ||
                (snapshotBackup != null && snapshotBackup.isAfter(preferenceBackup))
            ? snapshotBackup
            : preferenceBackup;
        _destinationStatus = 'accessible';
      });
      _rememberViewState();
    } catch (_) {
      if (mounted) setState(() => _destinationStatus = 'unavailable');
    } finally {
      if (mounted) {
        setState(() => _scanningSnapshots = false);
        _rememberViewState();
      }
    }
  }


  Future<void> _configureRecoveryPassphrase({bool createInitialBackup = true}) async {
    final passphrase = TextEditingController();
    final confirmation = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Recovery passphrase'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'This passphrase will protect portable backups so they can be restored on another phone. Resonate keeps a locally encrypted copy protected by Android Keystore, but the passphrase is never included in a backup. Changing it does not re-encrypt older snapshots; keep the old passphrase to restore those. Keep your recovery passphrase somewhere safe.',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: passphrase,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Passphrase (at least 12 characters)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: confirmation,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Confirm passphrase'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save securely'),
          ),
        ],
      ),
    );
    if (accepted != true) {
      passphrase.dispose();
      confirmation.dispose();
      return;
    }
    try {
      if (passphrase.text.trim().length < 12 ||
          passphrase.text != confirmation.text) {
        throw ArgumentError(
          'Passphrases must match and contain at least 12 characters.',
        );
      }
      await ResonateBackupService.setRecoveryPassphrase(
        passphrase.text,
        createInitialBackup: createInitialBackup,
      );
      if (mounted) {
        setState(() => _hasRecoveryPassphrase = true);
        _rememberViewState();
        _message('Recovery passphrase protected by Android Keystore.');
      }
    } catch (error) {
      if (mounted) _message('Could not save recovery passphrase: $error');
    } finally {
      passphrase.dispose();
      confirmation.dispose();
    }
  }

  Future<String?> _requestRestorePassphrase() async {
    final controller = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Unlock encrypted backup'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Enter the exact recovery passphrase used when this backup was created. '
              'This is required when restoring on a new phone or after reinstalling Resonate.',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              autofocus: true,
              obscureText: true,
              onSubmitted: (value) => Navigator.pop(dialogContext, value),
              decoration: const InputDecoration(labelText: 'Recovery passphrase'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Unlock'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (entered == null) return null;
    if (entered.trim().length < 12) {
      _message('The recovery passphrase must contain at least 12 characters.');
      return null;
    }
    return entered;
  }

  Future<void> _chooseFolder({bool createInitialBackup = true}) async {
    setState(() => _busy = true);
    try {
      final name = await ResonateBackupService.chooseDocumentsFolder();
      if (name != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('resonate_backup_folder_label_v1', name);
        if (mounted) setState(() {
          _folderName = name;
          _destinationStatus = 'checking';
        });
        // Discover existing snapshots immediately after selecting a folder.
        // Importing must never depend on automatic-backup consent or a new run.
        await _refreshSnapshots();
        _message('Backup destination set to $name. Existing Resonate backups are being checked; new backups will be stored in a dedicated Backups subfolder.');
        if (createInitialBackup && _enabled) _startInitialBackup();
      }
    } catch (error) {
      if (mounted) _message('Could not select a backup folder: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('I agree')),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _toggleBackups(bool value) async {
    if (value) {
      if (!_hasRecoveryPassphrase) {
        await _configureRecoveryPassphrase();
        if (!_hasRecoveryPassphrase) return;
      }
      if (!await ResonateBackupService.hasDestination()) {
        await _chooseFolder();
        if (!await ResonateBackupService.hasDestination()) return;
      }
      final accepted = await _confirm(
        'Enable automatic backups?',
        'Resonate will save backups in the folder you selected, using Backups, Settings, Equalizer and Intelligence subfolders. These files stay on your device or storage provider; Resonate does not upload them. You can turn this off or delete the files at any time.',
      );
      if (!accepted) return;
    }
    await _applyConsent(value, _includeProgress);
  }

  Future<void> _toggleProgress(bool value) async {
    if (value) {
      final accepted = await _confirm(
        'Include analysis and listening progress?',
        'This adds your library database and learned progress to backups: BPM and key results, DJ analysis and waveforms, playlists, favorites, listening history, saved queue, hot cues, transition presets and learning, per-track EQ memory, generated mixes, seek/replay memory, and compact Intelligence patterns and feedback. It may contain listening patterns and track metadata. Music files and audio are never copied.',
      );
      if (!accepted) return;
    }
    await _applyConsent(_enabled, value);
  }

  Future<void> _applyConsent(bool enabled, bool includeProgress) async {
    final previousEnabled = _enabled;
    final previousProgress = _includeProgress;
    // Switches reflect the user's choice immediately; persistence and worker
    // scheduling happen afterwards and do not wait for a complete backup.
    setState(() {
      _enabled = enabled;
      _includeProgress = includeProgress;
      _busy = true;
    });
    try {
      if (enabled && !await ResonateBackupService.hasDestination()) {
        await _chooseFolder(createInitialBackup: false);
        if (!await ResonateBackupService.hasDestination()) {
          if (mounted) setState(() {
            _enabled = previousEnabled;
            _includeProgress = previousProgress;
          });
          return;
        }
      }
      await ResonateBackupService.setConsent(
        enabled: enabled,
        includeProgress: includeProgress,
      );
      if (mounted) {
        _rememberViewState();
        _message(enabled ? 'Automatic backup consent saved.' : 'Automatic backups paused.');
      }
      if (enabled) {
        // Generate the first recovery point separately. A slow SAF provider or
        // PBKDF2 operation must not hold the switch in its old position.
        _startInitialBackup();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _enabled = previousEnabled;
          _includeProgress = previousProgress;
        });
        _rememberViewState();
        _message('Could not update backup settings: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startInitialBackup() {
    if (_backupRunning) {
      _backupRequestedAgain = true;
      return;
    }
    if (mounted) setState(() => _backupRunning = true);
    ResonateBackupService.maybeRunScheduledBackup(force: true).then((_) async {
      await _refreshSnapshots();
      if (mounted) _message('Initial recovery backup completed.');
    }).catchError((Object error) {
      if (mounted) _message('Backup scheduling was saved, but the initial backup failed: $error');
    }).whenComplete(() {
      if (mounted) {
        setState(() => _backupRunning = false);
        if (_backupRequestedAgain && _enabled) {
          _backupRequestedAgain = false;
          _startInitialBackup();
        } else {
          _backupRequestedAgain = false;
        }
      }
    });
  }

  Future<void> _restoreSnapshot(Map<String, dynamic> snapshot) async {
    final name = snapshot['name']?.toString() ?? '';
    if (name.isEmpty) return;
    final hasProgress = snapshot['hasProgress'] == true;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: Text(
          '${snapshot['encrypted'] == true ? 'Encrypted backup: enter the same recovery passphrase used when it was created. ' : 'Legacy plaintext backup: this older snapshot is not password-protected. '}' +
              (hasProgress
                  ? 'Choose what to restore. Full recovery replaces the current library database with the saved copy, including BPM, key, DJ analysis, waveform progress, playlists and listening history. A validated pre-restore copy is retained locally.'
                  : 'This snapshot contains configuration only. It will restore general settings, EQ/DSP and Intelligence preferences. It does not contain analysis progress.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, 'settings'), child: const Text('Settings only')),
          if (hasProgress)
            FilledButton(onPressed: () => Navigator.pop(context, 'full'), child: const Text('Settings + progress')),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'full') {
      final confirmed = await _confirm(
        'Replace current library progress?',
        'This is a second confirmation. Resonate will replace the current library database with the selected snapshot, including analysis, playlists, favorites, cues and listening history. A local safety snapshot is created first, but changes made since the selected backup will be replaced. Continue only if this is the recovery point you intend to use.',
      );
      if (!mounted || !confirmed) return;
    }
    if (snapshot['encrypted'] == true) {
      final passphrase = await _requestRestorePassphrase();
      if (!mounted || passphrase == null) return;
      try {
        await ResonateBackupService.verifyRecoveryPassphrase(name, passphrase);
        if (!mounted) return;
        await ResonateBackupService.setRecoveryPassphrase(
          passphrase,
          createInitialBackup: false,
        );
        if (mounted) {
          setState(() => _hasRecoveryPassphrase = true);
          _rememberViewState();
        }
      } catch (error) {
        if (mounted) _message('Could not unlock recovery passphrase: $error');
        return;
      }
    }
    if (!mounted) return;
    // Resolve long-lived application providers before the first restore await.
    // The route may be popped while the transaction is running; looking them up
    // through BuildContext afterwards would throw and skip live-state recovery.
    final equalizer = context.read<EqualizerProvider>();
    final audioEffects = context.read<AudioEffectsProvider>();
    final music = context.read<MusicProvider>();
    final djMode = context.read<DjModeProvider>();
    final crossfade = context.read<CrossfadeProvider>();
    final playbackFeatures = context.read<PlaybackFeaturesProvider>();
    final theme = context.read<ThemeProvider>();
    final visualization = context.read<AudioVisualizationProvider>();
    final askResonate = context.read<AskResonateController>();
    final intelligence = context.read<IntelligenceProvider>();
    final library = context.read<LibraryProvider>();
    final playlists = context.read<PlaylistProvider>();
    final listeningHistory = context.read<ListeningHistoryProvider>();

    setState(() {
      _busy = true;
      _restoreIncludesProgress = choice == 'full';
      _restoreStatus = 'Checking backup integrity…';
    });
    var restoreCommitted = false;
    try {
      final restoreVerification = await ResonateBackupService.restoreSnapshot(
        name,
        includeProgress: choice == 'full',
        onProgress: (stage) {
          if (mounted) setState(() => _restoreStatus = stage);
        },
      );
      if (choice == 'full' &&
          (restoreVerification?['verified'] != true ||
              restoreVerification?['schemaVersion'] != 11 ||
              restoreVerification?['rowCounts'] is! Map)) {
        throw StateError(
          'The database was activated, but Resonate did not receive a complete schema-11 verification report.',
        );
      }
      restoreCommitted = true;
      if (mounted) {
        setState(() => _restoreStatus = 'Refreshing live library, playback, settings and progress…');
      }

      // The transaction is application-owned, not route-owned. Continue
      // rehydration even if this screen was dismissed during the restore.
      // A failure in one projection must not prevent the others from refreshing.
      if (choice == 'full') {
        DatabaseHelper.signalDatabaseRestored();
      }
      final refreshErrors = <String>[];
      Future<void> refresh(String label, Future<void> Function() operation) async {
        try {
          await operation();
        } catch (error) {
          refreshErrors.add('$label: $error');
        }
      }

      await refresh('Equalizer', equalizer.reloadFromSavedSettings);
      await refresh('Audio effects', audioEffects.reloadFromSavedSettings);
      await refresh(
        'Playback settings',
        () => music.reloadPlaybackSettingsAfterRestore(
          restoreProgress: choice == 'full',
        ),
      );
      await refresh('DJ mode', djMode.reloadFromSavedSettings);
      await refresh('Crossfade', crossfade.reloadFromSavedSettings);
      await refresh('Playback features', playbackFeatures.reloadFromSavedSettings);
      await refresh('Appearance', theme.loadFromPrefs);
      await refresh('Visualization', visualization.reloadFromSavedSettings);
      await refresh('Ask Resonate', askResonate.reloadFromSavedSettings);
      await refresh('Intelligence', intelligence.reloadFromSavedSettings);
      await refresh('Library', library.reloadAfterBackupRestore);
      if (choice == 'full') {
        await refresh('Playlists', playlists.reloadAfterBackupRestore);
        await refresh('Listening history', listeningHistory.load);
      }
      if (refreshErrors.isNotEmpty) {
        throw StateError(
          'The data restore committed, but some live views need attention: ${refreshErrors.join('; ')}',
        );
      }
      await _refreshSnapshots();
      if (mounted && choice == 'full') {
        final rowCounts = (restoreVerification!['rowCounts'] as Map).map(
          (key, value) => MapEntry(key.toString(), (value as num).toInt()),
        );
        final summary = [
          'Tracks: ${rowCounts['songs'] ?? 0}',
          'Playlists: ${rowCounts['playlists'] ?? 0}',
          'Playlist entries: ${rowCounts['playlist_songs'] ?? 0}',
          'Favourites: ${rowCounts['favorites'] ?? 0}',
          'Listening events: ${rowCounts['listening_events'] ?? 0}',
          'DJ analyses: ${rowCounts['song_dj_analysis'] ?? 0}',
          'DJ profiles: ${rowCounts['song_dj_profiles'] ?? 0}',
          'Waveform chunks: ${rowCounts['dj_waveform_chunks'] ?? 0}',
          'Saved DJ mix projects: ${rowCounts['dj_mix_projects'] ?? 0}',
        ].join('\\n');
        final comparisonSummary = restoreVerification?['rowCountsCompared'] == true
            ? 'The schema-11 database was activated and its row counts match the backup manifest.'
            : 'The schema-11 database was activated and its row counts were measured. This older backup did not contain saved row-count metadata for comparison.';
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Full recovery verified'),
            content: Text(
              '$comparisonSummary\\n\\n$summary\\n\\nMusic files are not included in backups. If files were moved or removed, scan the library to reconnect them.',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Done'),
              ),
            ],
          ),
        );
      } else if (mounted) {
        _message('Settings restored and audio settings applied immediately.');
      }
    } catch (error) {
      if (error is RestoreCommittedException) {
        restoreCommitted = true;
      }
      if (mounted) {
        if (error is RestoreCommittedException) {
          _message(
            'Your restored data is committed. A final cleanup step needs recovery; '
            'close and reopen Resonate when convenient so startup can finish it. '
            'Details: ${error.cause}',
          );
        } else {
          _message(restoreCommitted
              ? 'Data was restored, but some live views could not refresh: $error'
              : 'Restore could not be completed: $error');
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _restoreStatus = null;
        });
      }
    }
  }

  List<String> get _restoreStages => [
        'Checking backup integrity…',
        'Decrypting saved settings…',
        'Creating a safety snapshot of the current app…',
        if (_restoreIncludesProgress)
          'Restoring the saved library and analysis database…',
        'Applying playback and appearance settings…',
        'Applying EQ and DSP settings…',
        'Applying Intelligence settings…',
        if (_restoreIncludesProgress)
          'Restoring listening and analysis preferences…',
        'Committing restored data…',
        if (_restoreIncludesProgress) ...[
          'Finalizing restored library database…',
          'Refreshing restored library scan state…',
        ],
        'Finalizing restored settings…',
        'Refreshing live playback, Intelligence and listening history…',
      ];

  Widget _restoreProgressPanel(BuildContext context) {
    final stages = _restoreStages;
    final status = _restoreStatus ?? stages.first;
    var active = stages.indexWhere((stage) => status.startsWith(stage));
    if (active < 0) {
      active = status.startsWith('Refreshing') ? stages.length - 1 : 0;
    }
    final scheme = Theme.of(context).colorScheme;
    return ResonateGlassCard(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    value: (active + 1) / stages.length,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Restoring your Resonate data',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              )),
                      const SizedBox(height: 3),
                      Text('Stage ${active + 1} of ${stages.length} · You can leave this screen; restore continues',
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: (active + 1) / stages.length,
                minHeight: 7,
              ),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < stages.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      i < active
                          ? Icons.check_circle_rounded
                          : i == active
                              ? Icons.sync_rounded
                              : Icons.radio_button_unchecked_rounded,
                      size: 19,
                      color: i < active
                          ? const Color(0xFF35B879)
                          : i == active
                              ? scheme.primary
                              : scheme.onSurfaceVariant.withValues(alpha: 0.55),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        stages[i].replaceAll('…', ''),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontWeight: i == active ? FontWeight.w800 : FontWeight.w500,
                              color: i == active
                                  ? scheme.onSurface
                                  : scheme.onSurfaceVariant,
                            ),
                      ),
                    ),
                    if (i == active)
                      Text('IN PROGRESS',
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.4,
                              )),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Text(
              'This can take a little while for large libraries. Your backup is being verified and applied safely; do not close the app.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _backupNow() async {
    if (!_hasRecoveryPassphrase) {
      await _configureRecoveryPassphrase(createInitialBackup: false);
      if (!_hasRecoveryPassphrase) return;
    }
    if (!await ResonateBackupService.hasDestination()) {
      await _chooseFolder();
      if (!await ResonateBackupService.hasDestination()) return;
    }
    setState(() => _busy = true);
    try {
      await ResonateBackupService.createBackupNow();
      await _refreshSnapshots();
      if (mounted) _message('Recovery backup created successfully.');
    } catch (error) {
      if (mounted) _message('Backup could not be completed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) => ResonateGlassScaffold(
        title: const Text('Backup & Restore'),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 32),
                children: [
                  if (_restoreStatus != null) ...[
                    _restoreProgressPanel(context),
                    const SizedBox(height: 12),
                  ],
                  ResonateGlassCard(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.shield_moon_rounded, size: 34, color: Theme.of(context).colorScheme.primary),
                          const SizedBox(height: 10),
                          Text('Keep your Resonate progress safe', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          const Text('Choose a dedicated, preferably empty folder for Resonate backups. Android grants Resonate access to the selected folder and its contents, so avoid selecting your storage root or Downloads. Resonate creates a Backups subfolder there. After reinstalling, select the same folder again to reconnect existing backups.'),
                          const SizedBox(height: 10),
                          Text(
                            !_enabled
                                ? 'Automatic backups are paused'
                                : _hasRecoveryPassphrase
                                    ? 'Automatic backups are on'
                                    : 'Automatic backups need a recovery passphrase',
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: _enabled
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            _lastBackup == null ? 'No successful backup yet' : 'Last successful backup: $_lastBackup',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Encrypted snapshots are created after saved settings changes, when Resonate opens after the weekly interval, and by Android’s weekly background scheduler.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    leading: const Icon(Icons.folder_open_rounded),
                    title: const Text('Backup destination'),
                    subtitle: Text(_folderName ?? 'Choose Documents or another shared folder'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _busy ? null : _chooseFolder,
                  ),
                  ListTile(
                    leading: Icon(
                      _destinationStatus == 'accessible'
                          ? Icons.check_circle_outline_rounded
                          : _destinationStatus == 'unavailable'
                              ? Icons.error_outline_rounded
                              : Icons.folder_outlined,
                      color: _destinationStatus == 'unavailable'
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
                    title: const Text('Destination access'),
                    subtitle: Text(
                      _destinationStatus == 'accessible'
                          ? 'Resonate can read the selected backup folder.'
                          : _destinationStatus == 'unavailable'
                              ? 'The folder could not be accessed. Re-select it to restore backup access.'
                              : _destinationStatus == 'checking'
                                  ? 'Checking the selected folder for existing backups…'
                                  : 'No backup folder has been selected.',
                    ),
                    trailing: _destinationStatus == 'unavailable'
                        ? TextButton(onPressed: _busy ? null : _chooseFolder, child: const Text('Reconnect'))
                        : null,
                  ),
                  ListTile(
                    leading: Icon(
                      _workerStatus == 'success'
                          ? Icons.cloud_done_outlined
                          : _workerStatus == 'retrying' || _workerStatus == 'failed'
                              ? Icons.warning_amber_rounded
                              : Icons.schedule_rounded,
                    ),
                    title: const Text('Weekly backup scheduler'),
                    subtitle: Text(
                      _workerStatus == 'success'
                          ? 'Last worker run succeeded${_workerStatusAt == null ? '' : ' · $_workerStatusAt'}'
                          : _workerStatus == 'scheduled'
                              ? 'Encrypted weekly backups are scheduled. Android may defer them while the device is idle or battery-restricted.'
                              : _workerStatus == 'retrying' || _workerStatus == 'failed' || _workerStatus == 'paused'
                                  ? 'Last worker status: $_workerStatus${_workerStatusDetail == null ? '' : ' · $_workerStatusDetail'}'
                                  : 'No worker result recorded yet. Android may defer work while the device is idle or battery-restricted.',
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.password_rounded),
                    title: const Text('Recovery passphrase'),
                    subtitle: Text(
                      _hasRecoveryPassphrase
                          ? 'Required for encrypted backups. It is stored only on this device; a new phone needs the same passphrase entered again. If it is lost, encrypted backups cannot be recovered.'
                          : 'Set a passphrase before creating encrypted backups.',
                    ),
                    trailing: TextButton(
                      onPressed: _busy ? null : _configureRecoveryPassphrase,
                      child: Text(_hasRecoveryPassphrase ? 'Change' : 'Set up'),
                    ),
                  ),
                  SwitchListTile.adaptive(
                    secondary: const Icon(Icons.backup_rounded),
                    title: const Text('Automatic backups'),
                    subtitle: Text(_hasRecoveryPassphrase ? 'Back up after saved settings changes and weekly. Android may defer background work.' : 'A recovery passphrase is required before automatic backups can run.'),
                    value: _enabled,
                    onChanged: _busy ? null : _toggleBackups,
                  ),
                  SwitchListTile.adaptive(
                    secondary: const Icon(Icons.analytics_outlined),
                    title: const Text('Include analysis & listening progress'),
                    subtitle: Text(
                      _progressBackupSupported
                          ? 'Separately encrypts your library database, analysis, playlists and listening history with your recovery passphrase.'
                          : 'Unavailable on this Android SQLite version. Settings-only encrypted backups remain available.',
                    ),
                    value: _includeProgress && _progressBackupSupported,
                    onChanged: _busy || !_progressBackupSupported || !_hasRecoveryPassphrase
                        ? null
                        : _toggleProgress,
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.lock_outline_rounded),
                    title: const Text('Privacy and control'),
                    subtitle: const Text('No cloud upload. Configuration backups exclude device paths and permissions. Listening history and analysis are included only with the separate progress consent above.'),
                  ),
                  const SizedBox(height: 18),
                  if (_scanningSnapshots) const ListTile(leading: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)), title: Text('Checking selected folder for existing backups…')),
                  if (_snapshots.isNotEmpty) Builder(
                    builder: (context) {
                      final latest = _snapshots.reduce((a, b) {
                        final at = a['createdAt'] is num ? (a['createdAt'] as num).toInt() : 0;
                        final bt = b['createdAt'] is num ? (b['createdAt'] as num).toInt() : 0;
                        return at >= bt ? a : b;
                      });
                      final latestHasProgress = latest['hasProgress'] == true;
                      final progressStatus = latest['progressBackupStatus']?.toString() ?? 'unknown';
                      final progressSummary = latestHasProgress
                          ? 'Settings plus analysis and listening progress are included.'
                          : progressStatus.startsWith('unavailable')
                              ? 'Settings are saved, but progress was unavailable (${progressStatus.replaceFirst('unavailable_', '')}).'
                              : 'Settings only. Analysis, playlists and listening history are not included in this snapshot.';
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          latestHasProgress ? Icons.library_music_rounded : Icons.settings_outlined,
                          color: progressStatus.startsWith('unavailable')
                              ? Theme.of(context).colorScheme.error
                              : null,
                        ),
                        title: const Text('Latest snapshot contents'),
                        subtitle: Text(progressSummary),
                      );
                    },
                  ),
                  Row(
                    children: [
                      Expanded(child: Text('Recovery history', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                      IconButton(
                        tooltip: 'Find existing backups',
                        onPressed: _busy || _scanningSnapshots || _destinationStatus == 'not_selected'
                            ? null
                            : _refreshSnapshots,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_snapshots.isEmpty)
                    ListTile(
                      leading: const Icon(Icons.history_rounded),
                      title: const Text('No recovery snapshots found'),
                      subtitle: Text(_folderName == null
                          ? 'Choose the folder that already contains your Resonate Backups folder.'
                          : _scanningSnapshots
                              ? 'Searching the selected folder…'
                              : 'No compatible snapshots were found. You can scan again or select the folder that directly contains your existing backup folders.'),
                    )
                  else
                    ..._snapshots.map((snapshot) {
                      final created = snapshot['createdAt'] is num
                          ? DateTime.fromMillisecondsSinceEpoch((snapshot['createdAt'] as num).toInt()).toLocal()
                          : null;
                      final hasProgress = snapshot['hasProgress'] == true;
                      return ListTile(
                        leading: Icon(hasProgress ? Icons.library_music_rounded : Icons.settings_backup_restore_rounded),
                        title: Text(snapshot['name']?.toString() ?? 'Resonate backup'),
                        subtitle: Text('${created ?? 'Date unavailable'} · ${snapshot['encrypted'] == true ? 'Encrypted settings' : 'Legacy plaintext'}'),
                        trailing: const Icon(Icons.restore_rounded),
                        onTap: _busy ? null : () => _restoreSnapshot(snapshot),
                      );
                    }),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _busy ? null : _backupNow,
                    icon: const Icon(Icons.save_rounded),
                    label: const Text('Create backup now'),
                  ),
                  if (_busy || _backupRunning) ...[
                    const SizedBox(height: 16),
                    const LinearProgressIndicator(),
                    if (_restoreStatus != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_restoreStatus!),
                      ),
                    if (_backupRunning) const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('Creating an encrypted recovery point in the background. You can continue using Resonate.'),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    'Automatic snapshots use authenticated encryption before leaving app-private storage. Android may defer weekly work until the device is available. After reinstalling, reselect this same backup destination and enter your recovery passphrase. Music files are never copied.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
      );
}
