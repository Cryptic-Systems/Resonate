import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../dj_engine/core/dj_types.dart';
import '../models/dsp_settings.dart';
import '../models/mix_project.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../services/manual_mix_arrangement_policy.dart';
import '../services/manual_mix_track_cue_policy.dart';
import '../services/manual_mix_transition_studio_policy.dart';
import '../services/manual_mix_track_adjustment_policy.dart';
import '../services/manual_mix_track_source_policy.dart';
import '../services/manual_mix_project_builder.dart';
import '../services/mix_execution_plan.dart';
import '../services/mix_export_naming.dart';
import '../services/mix_export_render_plan.dart';
import '../services/mix_project_repository.dart';
import '../services/mix_project_source_resolver.dart';
import 'dj_transition_studio_screen.dart';
import 'mix_transition_sfx_editor.dart';

/// Manual mix builder. It is deliberately independent of DJ auto-mix settings
/// and never starts playback or mutates the library queue.
class DjManualMixScreen extends StatefulWidget {
  const DjManualMixScreen({super.key, this.project, this.availableSongs});

  final MixProject? project;
  final List<Song>? availableSongs;

  @override
  State<DjManualMixScreen> createState() => _DjManualMixScreenState();
}

class _DjManualMixScreenState extends State<DjManualMixScreen> {
  final _nameController = TextEditingController();
  final _searchController = TextEditingController();
  final _repository = MixProjectRepository();
  late final DateTime _createdAt;
  late List<MixProjectTrack> _tracks;
  MixProject? _savedProject;
  bool _saving = false;
  bool _exporting = false;
  int _idSequence = 0;

  bool get _hasTwoIncludedTracks =>
      _tracks.where((track) => track.included).length >= 2;

  @override
  void initState() {
    super.initState();
    final existing = widget.project;
    _createdAt = existing?.createdAt ?? DateTime.now().toUtc();
    _nameController.text = existing?.name ?? 'Untitled mix';
    _tracks = List<MixProjectTrack>.of(existing?.tracks ?? const []);
    _savedProject = existing;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  String _newId(String prefix) =>
      '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_idSequence++}';

  void _addSong(Song song) {
    if (_exporting) return;
    if (_tracks.length >= MixProject.maxTracks) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A mix can contain at most 500 track occurrences.')),
      );
      return;
    }
    if (song.duration.inMilliseconds <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This track has no usable duration and cannot be added.')),
      );
      return;
    }
    setState(() {
      _tracks.add(MixProjectTrack(
        id: _newId('track'),
        songId: song.id,
        title: song.title,
        artist: song.artist,
        album: song.album,
        durationMs: song.duration.inMilliseconds,
      ));
    });
  }

  void _removeTrack(String occurrenceId) {
    if (_exporting) return;
    final index = _tracks.indexWhere((track) => track.id == occurrenceId);
    if (!ManualMixArrangementPolicy.canRemove(
      _tracks,
      index,
      transitions: _savedProject?.transitions ?? const [],
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unlock this track or its attached transition before removing it.')),
      );
      return;
    }
    setState(() => _tracks.removeAt(index));
  }

  void _toggleTrackLock(int index) {
    if (_exporting || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    setState(() {
      _tracks[index] = MixProjectTrack(
        id: track.id,
        songId: track.songId,
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationMs: track.durationMs,
        sourceFingerprint: track.sourceFingerprint,
        timelineStartMs: track.timelineStartMs,
        cueInMs: track.cueInMs,
        cueOutMs: track.cueOutMs,
        gainDb: track.gainDb,
        playbackRate: track.playbackRate,
        included: track.included,
        locked: !track.locked,
      );
    });
  }

  void _toggleTrackIncluded(int index) {
    if (_saving || _exporting || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final includedCount = _tracks.where((item) => item.included).length;
    if (track.included && includedCount == 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Keep at least one included track in the mix.')),
      );
      return;
    }
    setState(() {
      _tracks[index] = MixProjectTrack(
        id: track.id,
        songId: track.songId,
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationMs: track.durationMs,
        sourceFingerprint: track.sourceFingerprint,
        timelineStartMs: track.timelineStartMs,
        cueInMs: track.cueInMs,
        cueOutMs: track.cueOutMs,
        gainDb: track.gainDb,
        playbackRate: track.playbackRate,
        included: !track.included,
        locked: track.locked,
      );
    });
  }


  Future<void> _replaceTrackSource(int index) async {
    if (_saving || _exporting || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final candidates = (widget.availableSongs ?? context.read<LibraryProvider>().allSongs)
        .where((song) =>
            song.id != track.songId &&
            song.filePath.trim().isNotEmpty &&
            song.duration.inMilliseconds > 0)
        .toList(growable: false);
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No other playable library source is available to replace this track.')),
      );
      return;
    }
    final replacement = await showDialog<Song>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Replace source • ${track.title}'),
        content: SizedBox(
          width: double.maxFinite,
          height: 420,
          child: ListView.builder(
            itemCount: candidates.length,
            itemBuilder: (context, candidateIndex) {
              final song = candidates[candidateIndex];
              final seconds = song.duration.inSeconds;
              final duration = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
              return ListTile(
                title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${song.artist} • $duration', maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.of(dialogContext).pop(song),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (replacement == null || !mounted) return;
    final currentIndex = _tracks.indexWhere((item) => item.id == track.id);
    if (currentIndex < 0) return;
    try {
      final updated = ManualMixTrackSourcePolicy.replace(
        current: _tracks[currentIndex],
        source: replacement,
      );
      setState(() => _tracks[currentIndex] = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Source replaced with “${replacement.title}”. Review its cue points before export.')),
      );
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not replace source: $error')),
      );
    }
  }

  Future<void> _editTrackCues(int index) async {
    if (_saving || _exporting || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final cueInController = TextEditingController(
      text: ManualMixTrackCuePolicy.formatTimecode(track.cueInMs),
    );
    final cueOutController = TextEditingController(
      text: ManualMixTrackCuePolicy.formatTimecode(track.effectiveCueOutMs),
    );
    String? validationMessage;
    List<int>? selectedCues;
    try {
      final route = DialogRoute<List<int>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text('Source window • ${track.title}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Text('Set the portion of this occurrence used in the mix. Track length: ${_duration(track.durationMs)}.'),
                const SizedBox(height: 16),
                TextField(
                  controller: cueInController,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    labelText: 'Cue in (M:SS)',
                    hintText: '0:00',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: cueOutController,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    labelText: 'Cue out (M:SS)',
                    hintText: '3:30',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (validationMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    validationMessage!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final cueIn = ManualMixTrackCuePolicy.parseTimecode(
                    cueInController.text,
                  );
                  final cueOut = ManualMixTrackCuePolicy.parseTimecode(
                    cueOutController.text,
                  );
                  if (cueIn == null || cueOut == null ||
                      !ManualMixTrackCuePolicy.isValid(
                        durationMs: track.durationMs,
                        cueInMs: cueIn,
                        cueOutMs: cueOut,
                      )) {
                    setDialogState(() {
                      validationMessage =
                          'Enter valid M:SS values with cue-in before cue-out and cue-out no later than ${_duration(track.durationMs)}.';
                    });
                    return;
                  }
                  Navigator.of(dialogContext).pop([cueIn, cueOut]);
                },
                child: const Text('Apply'),
              ),
            ],
          ),
        ),
      );
      selectedCues = await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      cueInController.dispose();
      cueOutController.dispose();
    }
    if (selectedCues == null || !mounted) return;
    final appliedCues = selectedCues;
    final currentIndex = _tracks.indexWhere((item) => item.id == track.id);
    if (currentIndex < 0) return;
    setState(() {
      _tracks[currentIndex] = MixProjectTrack(
        id: track.id,
        songId: track.songId,
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationMs: track.durationMs,
        sourceFingerprint: track.sourceFingerprint,
        timelineStartMs: track.timelineStartMs,
        cueInMs: appliedCues[0],
        cueOutMs: appliedCues[1] == track.durationMs ? null : appliedCues[1],
        gainDb: track.gainDb,
        playbackRate: track.playbackRate,
        included: track.included,
        locked: track.locked,
      );
    });
  }


  Future<void> _editTrackAdjustments(int index) async {
    if (_saving || _exporting || index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];
    final gainController = TextEditingController(
      text: track.gainDb.toStringAsFixed(1),
    );
    final rateController = TextEditingController(
      text: track.playbackRate.toStringAsFixed(2),
    );
    String? validationMessage;
    List<double>? values;
    try {
      final route = DialogRoute<List<double>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text('Track levels • ${track.title}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                const Text('Gain: -60 to +12 dB. Playback rate: 0.50× to 2.00×.'),
                const SizedBox(height: 8),
                const Text(
                  'These adjustments are saved with the project, but the current offline renderer does not yet apply per-track gain or playback rate. Export will be blocked while either value differs from its default.',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: gainController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Gain (dB)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: rateController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Playback rate (×)',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (validationMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    validationMessage!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final gain = double.tryParse(gainController.text.trim());
                  final rate = double.tryParse(rateController.text.trim());
                  if (gain == null || rate == null ||
                      !ManualMixTrackAdjustmentPolicy.isValid(
                        gainDb: gain,
                        playbackRate: rate,
                      )) {
                    setDialogState(() {
                      validationMessage =
                          'Enter finite values: gain -60 to +12 dB and playback rate 0.50× to 2.00×.';
                    });
                    return;
                  }
                  Navigator.of(dialogContext).pop([gain, rate]);
                },
                child: const Text('Apply'),
              ),
            ],
          ),
        ),
      );
      values = await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      gainController.dispose();
      rateController.dispose();
    }
    if (values == null || !mounted) return;
    final appliedValues = values;
    final currentIndex = _tracks.indexWhere((item) => item.id == track.id);
    if (currentIndex < 0) return;
    setState(() {
      _tracks[currentIndex] = MixProjectTrack(
        id: track.id,
        songId: track.songId,
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationMs: track.durationMs,
        sourceFingerprint: track.sourceFingerprint,
        timelineStartMs: track.timelineStartMs,
        cueInMs: track.cueInMs,
        cueOutMs: track.cueOutMs,
        gainDb: appliedValues[0],
        playbackRate: appliedValues[1],
        included: track.included,
        locked: track.locked,
      );
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    if (_exporting) return;
    if (newIndex > oldIndex) newIndex--;
    if (!ManualMixArrangementPolicy.canMove(
      _tracks,
      oldIndex: oldIndex,
      newIndex: newIndex,
      transitions: _savedProject?.transitions ?? const [],
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unlock the affected track or transition before changing this order.'),
        ),
      );
      return;
    }
    if (oldIndex == newIndex) return;
    setState(() {
      final track = _tracks.removeAt(oldIndex);
      _tracks.insert(newIndex, track);
    });
  }

  MixProject _buildProject() => const ManualMixProjectBuilder().build(
    id: _newId('manual-mix'),
    name: _nameController.text.trim(),
    createdAt: _createdAt,
    modifiedAt: DateTime.now().toUtc(),
    tracks: _tracks,
    existing: _savedProject,
    newTransitionId: () => _newId('transition'),
  );

  Future<void> _handleRevisionConflict() async {
    final staleProject = _savedProject;
    if (staleProject == null || !mounted) return;
    MixProject? latest;
    try {
      latest = await _repository.load(staleProject.id);
    } catch (_) {
      latest = null;
    }
    if (!mounted) return;
    final latestProject = latest;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('This mix changed elsewhere'),
        content: Text(
          latestProject == null
              ? 'The saved project is no longer available. Your current edits are still here; save them as a new project to keep them.'
              : 'Another editor saved a newer revision. Reload it and discard these unsaved edits, or save your current edits as a separate project.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('cancel'),
            child: const Text('Keep editing'),
          ),
          if (latestProject != null)
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop('reload'),
              child: const Text('Reload latest'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('copy'),
            child: const Text('Save my edits as copy'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'cancel') return;
    if (choice == 'reload' && latestProject != null) {
      setState(() {
        _nameController.text = latestProject.name;
        _tracks = List<MixProjectTrack>.of(latestProject.tracks);
        _savedProject = latestProject;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reloaded the latest saved mix revision.')),
      );
      return;
    }
    if (choice == 'copy') {
      final previous = _savedProject;
      setState(() => _savedProject = null);
      try {
        final copy = await _repository.create(_buildProject());
        if (!mounted) return;
        setState(() => _savedProject = copy);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Your edits were saved as a separate mix (“${copy.name}”).')),
        );
      } catch (error) {
        if (mounted) {
          setState(() => _savedProject = previous);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not save a separate copy: $error')),
          );
        }
      }
    }
  }

  Future<MixProject?> _persistDraft({bool showMessage = true}) async {
    if (_saving) return null;
    setState(() => _saving = true);
    try {
      final project = _buildProject();
      final saved = _savedProject == null
          ? await _repository.create(project)
          : await _repository.save(project, expectedRevision: _savedProject!.revision);
      if (!mounted) return null;
      setState(() => _savedProject = saved);
      if (showMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved “${saved.name}” • ${saved.tracks.length} track(s) • revision ${saved.revision}')),
        );
      }
      return saved;
    } catch (error) {
      if (!mounted) return null;
      if (error is MixProjectRevisionConflict) {
        await _handleRevisionConflict();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save this mix: $error')),
        );
      }
      return null;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveDraft() async {
    await _persistDraft();
  }

  Future<void> _exportMixProject() async {
    if (_saving || _exporting || !_hasTwoIncludedTracks) return;
    setState(() => _exporting = true);
    try {
      final project = await _persistDraft(showMessage: false);
      if (!mounted || project == null) return;

      final execution = const MixExecutionPlanCompiler().compile(project);
      if (!execution.canRender) {
        final errors = execution.issues
            .where((issue) => issue.severity == MixPlanIssueSeverity.error)
            .map((issue) => issue.message)
            .take(3)
            .join(' ');
        throw FormatException(errors.isEmpty
            ? 'This project is not ready to render.'
            : errors);
      }

      final sourceUris = const MixProjectSourceResolver().resolve(
        tracks: execution.tracks,
        librarySongs: context.read<LibraryProvider>().allSongs,
      );

      final dspSnapshot = await DspSettings.load();
      final renderPlan = MixExportRenderPlan.fromExecutionPlan(
        executionPlan: execution,
        sourceUrisBySongId: sourceUris,
        dspSettings: dspSnapshot.toJson(),
      );
      final artists = execution.tracks
          .map((track) => track.artist.trim())
          .where((artist) => artist.isNotEmpty)
          .toSet()
          .toList(growable: false);
      final displayName = mixExportNameForScope(project.name);
      final metadata = MixExportMetadata(
        title: project.name,
        artists: artists.isEmpty ? const ['Various Artists'] : artists,
        album: 'Resonate DJ Mixes',
        trackListing: [
          for (var index = 0; index < execution.tracks.length; index++)
            '${index + 1}. ${execution.tracks[index].title} — ${execution.tracks[index].artist}',
        ],
      );
      final jobId = await MixExportRenderPlanBridge.enqueue(
        plan: renderPlan,
        metadata: metadata,
        bitrateKbps: execution.bitrateKbps,
        displayName: '$displayName.mp3',
      );
      var historyLinkFailed = false;
      try {
        final linkedProject = MixProject(
          id: project.id,
          name: project.name,
          createdAt: project.createdAt,
          modifiedAt: DateTime.now().toUtc(),
          creationMode: project.creationMode,
          revision: project.revision,
          tracks: project.tracks,
          transitions: project.transitions,
          settings: project.settings,
          automation: project.automation,
          analysisSnapshotVersion: project.analysisSnapshotVersion,
          rendererVersion: project.rendererVersion,
          exportIds: [...project.exportIds, jobId],
          sourcePlaylistId: project.sourcePlaylistId,
        );
        final linked = await _repository.save(
          linkedProject,
          expectedRevision: project.revision,
        );
        if (mounted) setState(() => _savedProject = linked);
      } catch (_) {
        // The native job already owns an immutable snapshot. A concurrent
        // project edit must not roll it back merely to attach export history.
        historyLinkFailed = true;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(historyLinkFailed
              ? '“${project.name}” MP3 export queued, but its project history link could not be saved.'
              : '“${project.name}” MP3 export queued. Job: ${jobId.substring(0, jobId.length < 8 ? jobId.length : 8)}'),
          duration: const Duration(seconds: 6),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not export this mix: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _editMixSettings() async {
    if (_saving || _exporting) return;
    final saved = await _persistDraft(showMessage: false);
    if (!mounted || saved == null) return;
    final project = _buildProject();
    final initial = project.settings;
    final transitionController = TextEditingController(text: initial.transitionDurationMs.toString());
    final targetController = TextEditingController(
      text: initial.targetDurationMs == null ? '' : (initial.targetDurationMs! ~/ 60000).toString(),
    );
    final peakController = TextEditingController(text: initial.peakCeilingDb.toString());
    var sampleRate = initial.sampleRate;
    var bitrate = initial.bitrateKbps;
    var curve = initial.crossfadeCurve;
    var progression = initial.energyProgression;
    var beatMatch = initial.beatMatch;
    var phraseAlign = initial.phraseAlign;
    var normalize = initial.normalize;
    String? validationMessage;
    List<Object?>? values;
    try {
      final route = DialogRoute<List<Object?>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Mix settings'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: transitionController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Default transition duration (ms)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: targetController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Target duration (minutes, optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: sampleRate,
                    decoration: const InputDecoration(labelText: 'Sample rate', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 32000, child: Text('32 kHz')),
                      DropdownMenuItem(value: 44100, child: Text('44.1 kHz')),
                      DropdownMenuItem(value: 48000, child: Text('48 kHz')),
                    ],
                    onChanged: (value) { if (value != null) setDialogState(() => sampleRate = value); },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: bitrate,
                    decoration: const InputDecoration(labelText: 'MP3 bitrate', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 128, child: Text('128 kbps')),
                      DropdownMenuItem(value: 192, child: Text('192 kbps')),
                      DropdownMenuItem(value: 256, child: Text('256 kbps')),
                      DropdownMenuItem(value: 320, child: Text('320 kbps')),
                    ],
                    onChanged: (value) { if (value != null) setDialogState(() => bitrate = value); },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: curve,
                    decoration: const InputDecoration(labelText: 'Crossfade curve', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 'linear', child: Text('Linear')),
                      DropdownMenuItem(value: 'equal_power', child: Text('Equal power')),
                      DropdownMenuItem(value: 'ease_in', child: Text('Ease in')),
                      DropdownMenuItem(value: 'ease_out', child: Text('Ease out')),
                      DropdownMenuItem(value: 'ease_in_out', child: Text('Ease in / out')),
                    ],
                    onChanged: (value) { if (value != null) setDialogState(() => curve = value); },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<MixEnergyProgression>(
                    initialValue: progression,
                    decoration: const InputDecoration(labelText: 'Energy progression', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: MixEnergyProgression.preserve, child: Text('Preserve')),
                      DropdownMenuItem(value: MixEnergyProgression.build, child: Text('Build')),
                      DropdownMenuItem(value: MixEnergyProgression.calm, child: Text('Calm')),
                    ],
                    onChanged: (value) { if (value != null) setDialogState(() => progression = value); },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: peakController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: const InputDecoration(labelText: 'Peak ceiling (dB)', helperText: '-12 to 0 dB', border: OutlineInputBorder()),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Renderer limitation: beat match, phrase alignment, normalization, energy progression, and non-default peak ceilings are saved in the project, but current offline export will reject these processing settings until renderer support is added.',
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Beat match'),
                    value: beatMatch,
                    onChanged: (value) => setDialogState(() => beatMatch = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Phrase alignment'),
                    value: phraseAlign,
                    onChanged: (value) => setDialogState(() => phraseAlign = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Normalize output'),
                    value: normalize,
                    onChanged: (value) => setDialogState(() => normalize = value),
                  ),
                  if (validationMessage != null)
                    Text(validationMessage!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  final transitionMs = int.tryParse(transitionController.text.trim());
                  final targetText = targetController.text.trim();
                  final targetMinutes = targetText.isEmpty ? null : int.tryParse(targetText);
                  final peak = double.tryParse(peakController.text.trim());
                  if (transitionMs == null || transitionMs < 0 || transitionMs > 120000 ||
                      (targetText.isNotEmpty && (targetMinutes == null || targetMinutes <= 0 || targetMinutes > 1440)) ||
                      peak == null || !peak.isFinite || peak < -12 || peak > 0) {
                    setDialogState(() {
                      validationMessage = 'Check transition duration (0–120000 ms), target duration (1–1440 minutes), and peak ceiling (-12–0 dB).';
                    });
                    return;
                  }
                  Navigator.of(dialogContext).pop(<Object?>[
                    transitionMs,
                    targetMinutes == null ? null : targetMinutes * 60000,
                    sampleRate,
                    bitrate,
                    curve,
                    progression,
                    peak,
                    beatMatch,
                    phraseAlign,
                    normalize,
                  ]);
                },
                child: const Text('Apply'),
              ),
            ],
          ),
        ),
      );
      values = await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      transitionController.dispose();
      targetController.dispose();
      peakController.dispose();
    }
    if (values == null || !mounted) return;
    final settings = MixProjectSettings(
      transitionDurationMs: values[0] as int,
      targetDurationMs: values[1] as int?,
      sampleRate: values[2] as int,
      bitrateKbps: values[3] as int,
      crossfadeCurve: values[4] as String,
      energyProgression: values[5] as MixEnergyProgression,
      peakCeilingDb: values[6] as double,
      beatMatch: values[7] as bool,
      phraseAlign: values[8] as bool,
      normalize: values[9] as bool,
      channels: initial.channels,
    );
    final updated = MixProject(
      id: project.id,
      name: project.name,
      createdAt: project.createdAt,
      modifiedAt: DateTime.now().toUtc(),
      creationMode: project.creationMode,
      revision: project.revision,
      tracks: project.tracks,
      transitions: project.transitions,
      settings: settings,
      automation: project.automation,
      analysisSnapshotVersion: project.analysisSnapshotVersion,
      rendererVersion: project.rendererVersion,
      exportIds: project.exportIds,
      sourcePlaylistId: project.sourcePlaylistId,
    );
    setState(() => _saving = true);
    try {
      final persisted = await _repository.save(updated, expectedRevision: project.revision);
      if (!mounted) return;
      setState(() => _savedProject = persisted);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mix settings saved.')),
      );
    } catch (error) {
      if (mounted) {
        if (error is MixProjectRevisionConflict) {
          await _handleRevisionConflict();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not save mix settings: $error')),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openTransitionStudio(int index) async {
    if (_saving || _exporting || index < 0 || index + 1 >= _tracks.length) {
      return;
    }
    final outgoingTrack = _tracks[index];
    final incomingTrack = _tracks[index + 1];
    if (!outgoingTrack.included || !incomingTrack.included) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Both adjacent tracks must be included before auditioning their transition.'),
        ),
      );
      return;
    }

    final songs = context.read<LibraryProvider>().allSongs;
    Song? outgoingSong;
    Song? incomingSong;
    for (final song in songs) {
      if (song.id == outgoingTrack.songId) outgoingSong = song;
      if (song.id == incomingTrack.songId) incomingSong = song;
    }
    if (outgoingSong == null || incomingSong == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Both source tracks must be available in the library before opening Transition Studio.'),
        ),
      );
      return;
    }

    final saved = await _persistDraft(showMessage: false);
    if (!mounted || saved == null) return;

    final result = await Navigator.of(context).push<DjTransitionStudioResult>(
      MaterialPageRoute(
        builder: (_) => DjTransitionStudioScreen(
          initialOutgoing: outgoingSong,
          initialIncoming: incomingSong,
          returnSelectionToMix: true,
        ),
      ),
    );
    if (!mounted || result == null) return;

    final currentIndex = _tracks.indexWhere((track) => track.id == outgoingTrack.id);
    if (currentIndex < 0 ||
        currentIndex + 1 >= _tracks.length ||
        _tracks[currentIndex + 1].id != incomingTrack.id ||
        result.outgoingSongId != outgoingTrack.songId ||
        result.incomingSongId != incomingTrack.songId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The selected pair no longer matches this adjacent mix transition. Reopen Transition Studio from the current pair.'),
        ),
      );
      return;
    }

    try {
      final currentProject = _buildProject();
      final executionPlan = const MixExecutionPlanCompiler().compile(currentProject);
      final outgoingPlan = executionPlan.tracks.firstWhere(
        (track) => track.occurrenceId == outgoingTrack.id,
      );
      final updated = ManualMixTransitionStudioPolicy.apply(
        project: currentProject,
        outgoingOccurrenceId: outgoingTrack.id,
        incomingOccurrenceId: incomingTrack.id,
        candidate: result.candidate,
        outgoingOutputStartMs: outgoingPlan.outputStartMs,
        newTransitionId: _newId('transition'),
        sfxCue: result.sfxCue,
      );
      setState(() {
        _tracks = List<MixProjectTrack>.of(updated.tracks);
        _savedProject = updated;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Approved transition applied. Save the draft to keep the changes.'),
        ),
      );
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not apply the approved transition: $error')),
      );
    }
  }

  Future<void> _editTransition(int index) async {
    if (_saving || _exporting || index < 0 || index + 1 >= _tracks.length) return;
    final saved = await _persistDraft(showMessage: false);
    if (!mounted || saved == null) return;
    final project = _buildProject();
    if (index >= project.transitions.length) return;
    final transition = project.transitions[index];
    final durationController = TextEditingController(text: transition.durationMs.toString());
    final startController = TextEditingController(text: transition.startMs.toString());
    var selectedKind = transition.kind;
    var selectedLocked = transition.locked;
    var selectedCurve = transition.overrides['crossfadeCurve'] is String &&
        const {'linear', 'equal_power', 'ease_in', 'ease_out', 'ease_in_out'}
            .contains(transition.overrides['crossfadeCurve'])
        ? transition.overrides['crossfadeCurve'] as String
        : null;
    String? validationMessage;
    List<Object?>? values;
    try {
      final route = DialogRoute<List<Object?>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text('Transition • ${_tracks[index].title} → ${_tracks[index + 1].title}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<DjTransitionKind>(
                    initialValue: selectedKind,
                    decoration: const InputDecoration(labelText: 'Transition type', border: OutlineInputBorder()),
                    items: [
                      for (final kind in DjTransitionKind.values)
                        DropdownMenuItem(value: kind, child: Text(_transitionLabel(kind))),
                    ],
                    onChanged: selectedLocked ? null : (value) {
                      if (value != null) setDialogState(() => selectedKind = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: durationController,
                    enabled: !selectedLocked,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Duration (milliseconds)',
                      helperText: '0 uses the mix default; 1–120000 sets a local duration.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: startController,
                    enabled: !selectedLocked,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Transition start (milliseconds)',
                      helperText: '0 derives the start from the previous track; positive values set an explicit timeline position.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: selectedCurve,
                    decoration: const InputDecoration(labelText: 'Crossfade curve override', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem<String?>(value: null, child: Text('Use mix default')),
                      DropdownMenuItem<String?>(value: 'linear', child: Text('Linear')),
                      DropdownMenuItem<String?>(value: 'equal_power', child: Text('Equal power')),
                      DropdownMenuItem<String?>(value: 'ease_in', child: Text('Ease in')),
                      DropdownMenuItem<String?>(value: 'ease_out', child: Text('Ease out')),
                      DropdownMenuItem<String?>(value: 'ease_in_out', child: Text('Ease in / out')),
                    ],
                    onChanged: selectedLocked ? null : (value) => setDialogState(() => selectedCurve = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Lock transition settings'),
                    value: selectedLocked,
                    onChanged: (value) => setDialogState(() => selectedLocked = value),
                  ),
                  if (selectedKind != DjTransitionKind.safeCrossfade)
                    Text(
                      'This transition type can be saved, but the current offline renderer only exports safe crossfades. Export will remain blocked until renderer support is added.',
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  if (validationMessage != null)
                    Text(validationMessage!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  final duration = int.tryParse(durationController.text.trim());
                  final start = int.tryParse(startController.text.trim());
                  if (duration == null || duration < 0 || duration > 120000 ||
                      start == null || start < 0) {
                    setDialogState(() {
                      validationMessage = 'Enter duration from 0 to 120000 ms and a non-negative transition start.';
                    });
                    return;
                  }
                  Navigator.of(dialogContext).pop(<Object?>[
                    selectedKind, duration, start, selectedLocked, selectedCurve,
                  ]);
                },
                child: const Text('Apply'),
              ),
            ],
          ),
        ),
      );
      values = await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      durationController.dispose();
      startController.dispose();
    }
    if (values == null || !mounted) return;
    final overrides = Map<String, Object?>.of(transition.overrides);
    final curve = values[4] as String?;
    if (curve == null) {
      overrides.remove('crossfadeCurve');
    } else {
      overrides['crossfadeCurve'] = curve;
    }
    final replacement = MixProjectTransition(
      id: transition.id,
      outgoingTrackId: transition.outgoingTrackId,
      incomingTrackId: transition.incomingTrackId,
      kind: values[0] as DjTransitionKind,
      durationMs: values[1] as int,
      startMs: values[2] as int,
      locked: values[3] as bool,
      overrides: overrides,
      sfxCues: transition.sfxCues,
    );
    final transitions = List<MixProjectTransition>.of(project.transitions);
    transitions[index] = replacement;
    final updated = MixProject(
      id: project.id,
      name: project.name,
      createdAt: project.createdAt,
      modifiedAt: DateTime.now().toUtc(),
      creationMode: project.creationMode,
      revision: project.revision,
      tracks: project.tracks,
      transitions: transitions,
      settings: project.settings,
      automation: project.automation,
      analysisSnapshotVersion: project.analysisSnapshotVersion,
      rendererVersion: project.rendererVersion,
      exportIds: project.exportIds,
      sourcePlaylistId: project.sourcePlaylistId,
    );
    setState(() => _saving = true);
    try {
      final persisted = await _repository.save(updated, expectedRevision: project.revision);
      if (!mounted) return;
      setState(() => _savedProject = persisted);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved ${_transitionLabel(replacement.kind)} • ${replacement.durationMs} ms transition.')),
      );
    } catch (error) {
      if (mounted) {
        if (error is MixProjectRevisionConflict) {
          await _handleRevisionConflict();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not save transition: $error')),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _transitionLabel(DjTransitionKind kind) {
    switch (kind) {
      case DjTransitionKind.outroIntro:
        return 'Outro → intro';
      case DjTransitionKind.phraseBlend:
        return 'Phrase blend';
      case DjTransitionKind.breakdownDrop:
        return 'Breakdown drop';
      case DjTransitionKind.beatBlend:
        return 'Beat blend';
      case DjTransitionKind.energyBridge:
        return 'Energy bridge';
      case DjTransitionKind.safeCrossfade:
        return 'Safe crossfade';
    }
  }

  Future<void> _editTransitionSfx(int index) async {
    if (_saving || _exporting || index < 0 || index + 1 >= _tracks.length) return;
    // Persist the current arrangement first so cue edits always attach to a
    // stable, repository-owned transition occurrence pair.
    if (_savedProject == null ||
        _savedProject!.tracks.map((track) => track.id).join('|') !=
            _tracks.map((track) => track.id).join('|')) {
      await _saveDraft();
    }
    if (!mounted || _savedProject == null) return;

    final project = _buildProject();
    if (index >= project.transitions.length) return;
    final transition = project.transitions[index];
    if (transition.locked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unlock this transition before editing its sound effects.')),
      );
      return;
    }
    List<MixProjectSfxCue>? cues;
    try {
      cues = await showMixTransitionSfxEditor(
        context: context,
        transitionDurationMs: transition.durationMs,
        initialCues: transition.sfxCues,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load the SFX catalogue: $error')),
        );
      }
      return;
    }
    if (cues == null || !mounted) return;

    final replacement = MixProjectTransition(
      id: transition.id,
      outgoingTrackId: transition.outgoingTrackId,
      incomingTrackId: transition.incomingTrackId,
      kind: transition.kind,
      startMs: transition.startMs,
      durationMs: transition.durationMs,
      locked: transition.locked,
      overrides: transition.overrides,
      sfxCues: cues,
    );
    final transitions = List<MixProjectTransition>.of(project.transitions);
    transitions[index] = replacement;
    final updated = MixProject(
      id: project.id,
      name: project.name,
      createdAt: project.createdAt,
      modifiedAt: DateTime.now().toUtc(),
      creationMode: project.creationMode,
      revision: project.revision,
      tracks: project.tracks,
      transitions: transitions,
      settings: project.settings,
      automation: project.automation,
      analysisSnapshotVersion: project.analysisSnapshotVersion,
      rendererVersion: project.rendererVersion,
      exportIds: project.exportIds,
      sourcePlaylistId: project.sourcePlaylistId,
    );

    setState(() => _saving = true);
    try {
      final saved = await _repository.save(
        updated,
        expectedRevision: project.revision,
      );
      if (!mounted) return;
      setState(() => _savedProject = saved);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved ${cues.length} SFX cue(s) for ${_tracks[index].title} → ${_tracks[index + 1].title}.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        if (error is MixProjectRevisionConflict) {
          await _handleRevisionConflict();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not save transition cues: $error')),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _onTrackMenuAction(String action, int index) {
    if (action == 'source') {
      _replaceTrackSource(index);
    } else if (action == 'include') {
      _toggleTrackIncluded(index);
    } else if (action == 'adjust') {
      _editTrackAdjustments(index);
    } else if (action == 'cues') {
      _editTrackCues(index);
    } else if (action == 'transition') {
      _editTransition(index);
    } else if (action == 'studio') {
      _openTransitionStudio(index);
    } else if (action == 'studio') {
      _openTransitionStudio(index);
    } else if (action == 'sfx') {
      _editTransitionSfx(index);
    } else if (action == 'lock') {
      _toggleTrackLock(index);
    } else if (action == 'remove') {
      _removeTrack(_tracks[index].id);
    }
  }

  String _trackRole(int index) {
    if (_tracks.length == 1) return 'Opening / closing';
    if (index == 0) return 'Opening';
    if (index == _tracks.length - 1) return 'Closing';
    return 'Middle';
  }

  String _duration(int milliseconds) {
    final seconds = milliseconds ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_savedProject == null ? 'Manual Mix' : 'Edit Manual Mix'),
        actions: [
          IconButton(
            tooltip: 'Mix settings',
            onPressed: _saving || _exporting ? null : _editMixSettings,
            icon: const Icon(Icons.settings_rounded),
          ),
          IconButton(
            tooltip: 'Export mix to MP3',
            onPressed: _saving || _exporting || !_hasTwoIncludedTracks
                ? null
                : _exportMixProject,
            icon: _exporting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.file_upload_outlined),
          ),
          IconButton(
            tooltip: 'Save draft',
            onPressed: _saving || _exporting ? null : _saveDraft,
            icon: const Icon(Icons.save_rounded),
          ),
        ],
      ),
      body: Builder(
        builder: (context) {
          final library = widget.availableSongs == null
              ? context.watch<LibraryProvider>()
              : null;
          final allSongs = widget.availableSongs ?? library!.allSongs;
          final libraryInitialized = widget.availableSongs != null || library!.isInitialized;
          final query = _searchController.text.trim().toLowerCase();
          final available = allSongs.where((song) {
            if (song.filePath.trim().isEmpty || song.duration.inMilliseconds <= 0) return false;
            if (query.isEmpty) return true;
            return song.title.toLowerCase().contains(query) ||
                song.artist.toLowerCase().contains(query) ||
                song.album.toLowerCase().contains(query);
          }).toList(growable: false);
          final includedTracks = _tracks.where((track) => track.included).toList(growable: false);
          final totalMs = includedTracks.fold<int>(0, (sum, track) => sum + (track.effectiveCueOutMs - track.cueInMs));
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _nameController,
                      maxLength: 160,
                      enabled: !_exporting,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Mix name',
                        prefixIcon: Icon(Icons.edit_rounded),
                        border: OutlineInputBorder(),
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: Text('${_tracks.length} occurrences • ${includedTracks.length} included • ${_duration(totalMs)} active source time', style: theme.textTheme.bodySmall)),
                        if (_savedProject != null)
                          Text('Saved r${_savedProject!.revision}', style: theme.textTheme.labelSmall),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverToBoxAdapter(
                        child: Row(
                          children: [
                            Text('YOUR ARRANGEMENT', style: theme.textTheme.labelLarge),
                            const Spacer(),
                            Text('Drag to reorder', style: theme.textTheme.labelSmall),
                          ],
                        ),
                      ),
                    ),
                    if (_tracks.isEmpty)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: Text('Your mix is empty. Add tracks below in the order you want them to play.')),
                        ),
                      )
                    else
                      SliverReorderableList(
                        itemCount: _tracks.length,
                        onReorder: _reorder,
                        itemBuilder: (context, index) {
                          final track = _tracks[index];
                          return ListTile(
                            key: ValueKey(track.id),
                            leading: CircleAvatar(child: Text('${index + 1}')),
                            title: Text(track.included ? track.title : '${track.title} (excluded)', maxLines: 1, overflow: TextOverflow.ellipsis, style: track.included ? null : TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                            subtitle: Text('${_trackRole(index)} • ${track.artist} • ${ManualMixTrackCuePolicy.formatTimecode(track.cueInMs)}–${ManualMixTrackCuePolicy.formatTimecode(track.effectiveCueOutMs)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: PopupMenuButton<String>(
                              tooltip: 'Track and transition actions',
                              enabled: !_saving && !_exporting,
                              onSelected: (action) => _onTrackMenuAction(action, index),
                              itemBuilder: (context) => [
                                const PopupMenuItem(value: 'source', child: Text('Replace / relink source')),
                                PopupMenuItem(
                                  value: 'include',
                                  child: Text(track.included ? 'Exclude from mix' : 'Include in mix'),
                                ),
                                const PopupMenuItem(value: 'adjust', child: Text('Gain and playback rate')),
                                const PopupMenuItem(value: 'cues', child: Text('Source cue in / out')),
                                if (index + 1 < _tracks.length) ...[
                                  const PopupMenuItem(value: 'transition', child: Text('Transition settings')),
                                  const PopupMenuItem(value: 'studio', child: Text('Open Transition Studio preview')),
                                  const PopupMenuItem(value: 'sfx', child: Text('Transition sound effects')),
                                  const PopupMenuItem(
                                    value: 'studio',
                                    child: Text('Open Transition Studio preview'),
                                  ),
                                ],
                                PopupMenuItem(
                                  value: 'lock',
                                  child: Text(track.locked ? 'Unlock track position' : 'Lock track position'),
                                ),
                                PopupMenuItem(
                                  value: 'remove',
                                  enabled: !track.locked,
                                  child: const Text('Remove occurrence'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      sliver: SliverToBoxAdapter(
                        child: Row(
                          children: [
                            Text('ADD FROM YOUR LIBRARY', style: theme.textTheme.labelLarge),
                            const Spacer(),
                            Text('${available.length} available', style: theme.textTheme.labelSmall),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverToBoxAdapter(
                        child: TextField(
                          controller: _searchController,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search_rounded),
                            hintText: 'Search title, artist or album',
                            suffixIcon: _searchController.text.isEmpty ? null : IconButton(
                              onPressed: () { _searchController.clear(); setState(() {}); },
                              icon: const Icon(Icons.close_rounded),
                            ),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ),
                    if (!libraryInitialized)
                      const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
                    else if (available.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(child: Text(query.isEmpty ? 'No playable library tracks are available.' : 'No tracks match your search.')),
                        ),
                      )
                    else
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final song = available[index];
                            return ListTile(
                              leading: const Icon(Icons.music_note_rounded),
                              title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${song.artist} • ${_duration(song.duration.inMilliseconds)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: IconButton(
                                tooltip: 'Add track occurrence',
                                onPressed: _exporting || _tracks.length >= MixProject.maxTracks ? null : () => _addSong(song),
                                icon: const Icon(Icons.add_circle_outline_rounded),
                              ),
                            );
                          },
                          childCount: available.length,
                        ),
                      ),
                    const SliverToBoxAdapter(child: SizedBox(height: 20)),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saving || _exporting || _nameController.text.trim().isEmpty ? null : _saveDraft,
                      icon: _saving
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.save_rounded),
                      label: Text(_saving ? 'Saving…' : 'Save editable mix'),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
