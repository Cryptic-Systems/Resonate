import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/music_provider.dart';
import '../ui/resonate_glass.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/resonate_diagnostics.dart';
import '../services/dj_analysis_service.dart';

class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});
  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  bool _loading = true;
  Map<String, dynamic> _report = const {};
  String? _psychicSongId;
  Future<Map<String, dynamic>?>? _psychicReportFuture;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  String _scratchDeckSummary(Map<String, Object?>? diagnostics) {
    if (diagnostics == null || diagnostics['processorPresent'] != true) {
      return 'processor not attached';
    }
    int count(String key) => (diagnostics[key] as num?)?.toInt() ?? 0;
    final active = diagnostics['lastControlActive'] == true;
    final faulted = diagnostics['scratchRenderFaulted'] == true;
    return '${active ? 'control active' : 'control idle'} · '
        'rendered ${count('renderedBlocks')} · '
        'fallbacks ${count('activeRenderFallbacks')}'
        '${faulted ? ' · renderer faulted' : ''}';
  }

  String _scratchDeckDetails(Map<String, Object?>? diagnostics) {
    if (diagnostics == null || diagnostics['processorPresent'] != true) {
      return 'Native scratch processor is not attached to this deck.';
    }
    int count(String key) => (diagnostics[key] as num?)?.toInt() ?? 0;
    String yesNo(String key) => diagnostics[key] == true ? 'yes' : 'no';
    String millis(String key) {
      final value = diagnostics[key] as num?;
      return value == null ? 'unavailable' : '${(value / 1000).toStringAsFixed(1)} ms';
    }
    final velocity = diagnostics['lastControlVelocity'];
    final velocityText = velocity is num ? velocity.toStringAsFixed(2) : 'n/a';
    return [
      'Enabled: ${yesNo('scratchRenderingEnabled')} · configured: ${yesNo('configured')}',
      'Control: ${yesNo('lastControlActive')} · velocity: $velocityText',
      'PCM rendered: ${count('renderedBlocks')} total '
          '(track window ${count('windowRenderedBlocks')}, rolling ring ${count('ringRenderedBlocks')})',
      'Active blocks: ${count('activeControlBlocks')} · PCM blocks: ${count('pcmBlocks')}',
      'Timestamps: ${count('timestampMatches')} matched · ${count('timestampMisses')} missed',
      'Window misses: ${count('windowCacheMisses')} · render fallbacks: ${count('activeRenderFallbacks')}',
      'History: warm ${yesNo('historyWarm')} · monotonic ${yesNo('historyMonotonic')} · ring frames ${count('ringAvailableFrames')}/${count('ringCapacityFrames')}',
      'Cursor: ${millis('cursorMediaTimeUs')} · control anchor: ${millis('lastControlAnchorMediaTimeUs')}',
      'Renderer fault: ${yesNo('scratchRenderFaulted')} · mode: ${diagnostics['scratchRecoveryMode'] ?? 'unknown'}',
      'Protected PCM append rejections: ${count('protectedAppendRejections')}',
    ].join('\\n');
  }

  Future<void> _refresh() async {
    final report = await ResonateDiagnostics.snapshot();
    if (!mounted) return;
    setState(() {
      _report = report;
      _loading = false;
    });
  }

  Future<void> _export() async {
    try {
      final saved = await ResonateDiagnostics.exportReport();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(saved == null
              ? 'Save cancelled. The diagnostic report was not exported.'
              : 'Diagnostic report saved locally.')));
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not save diagnostics: $e')));
    }
  }

  Future<void> _reportProblem() async {
    final session = _report['session'] as Map?;
    final sessionId = session?['id']?.toString() ?? 'unknown';
    final summary = _report['summary'] as Map?;
    final crashes = summary?['crashCount'] ?? 0;
    final events = summary?['eventCount'] ?? 0;
    final uri = Uri(
      scheme: 'mailto',
      path: 'innotrepid@gmail.com',
      queryParameters: {
        'subject': 'Resonate problem report',
        'body':
            'Hi Resonate team,\n\nI am reporting a problem with Resonate.\n\nSession: $sessionId\nDiagnostic events: $events\nCrash records: $crashes\n\nWhat happened:\n\n',
      },
    );
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw Exception('No email app is available.');
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No email app is available on this device.')));
    }
  }

  Future<void> _clear() async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
              title: const Text('Delete diagnostic data?'),
              content: const Text(
                  'This deletes locally stored diagnostic events, crash records and feedback. Listening history and music are not affected.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Delete')),
              ],
            ));
    if (yes == true) {
      await ResonateDiagnostics.clearDiagnostics();
      await _refresh();
    }
  }

  void _showWhatCollected() => showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(
          title: Text('What is collected?'),
          content: Text(
              'Resonate records detailed local development telemetry: playback commands and state, queue changes, repeat and crossfade transitions, Media3/player state, DSP and controller arbitration, DJ/Intelligence decisions, app lifecycle, memory-pressure signals, Flutter/platform exceptions, stack traces, build mode and OS information. Diagnostic text is sanitized to redact common credentials and email addresses; full storage paths are reduced to filenames. Music/audio files, microphone recordings, contacts, passwords, access tokens, private keys and arbitrary file contents are not collected. Reports remain on this device until you explicitly export them; nothing is uploaded automatically.'),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final events = (_report['events'] as List?)?.length ?? 0;
    final crashes = (_report['crashes'] as List?)?.length ?? 0;
    final feedback = (_report['feedback'] as List?)?.length ?? 0;
    final summary = (_report['summary'] as Map?) ?? const {};
    final djFailures = (summary['djFailures'] as num?)?.toInt() ?? 0;
    final djSkips = (summary['djSkips'] as num?)?.toInt() ?? 0;
    final djApplied = (summary['djApplied'] as num?)?.toInt() ?? 0;
    final djHint = summary['djHealthHint']?.toString() ?? '';
    final intelStages = (summary['intelligenceStages'] as Map?)?.length ?? 0;
    final eventTypes = (summary['eventTypes'] as Map?) ?? const {};
    final audioUnderruns = eventTypes['media3_audio_underrun'] ?? 0;
    final gainDiscontinuities =
        eventTypes['media3_crossfade_gain_discontinuity'] ?? 0;
    final repeatEvents = (eventTypes['repeat_mode_command_requested'] ?? 0) +
        (eventTypes['repeat_mode_command_completed'] ?? 0);
    final dspHintEvents = eventTypes['media3_dsp_analysis_hint'] ?? 0;
    final dspHintSkippedEvents =
        eventTypes['media3_dsp_analysis_hint_skipped'] ?? 0;
    final droppedEvents = (_report['droppedEventCount'] as num?)?.toInt() ?? 0;
    final music = context.watch<MusicProvider>();
    final currentSong = music.currentSong;
    if (_psychicSongId != currentSong?.id) {
      _psychicSongId = currentSong?.id;
      _psychicReportFuture = currentSong == null
          ? null
          : DjAnalysisService().getPsychicAnalysis(currentSong.id);
    }
    final media3State = music.media3ShadowState;
    final scratchSummary = 'A: ${_scratchDeckSummary(media3State?.scratchDiagnosticsA)}\n'
        'B: ${_scratchDeckSummary(media3State?.scratchDiagnosticsB)}';

    return ResonateGlassScaffold(
      title: const Text('Privacy & Diagnostics'),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 36),
              children: [
                ResonateGlassCard(
                  padding: EdgeInsets.zero,
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(Icons.health_and_safety_rounded,
                              color: Theme.of(context).colorScheme.primary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text('Development diagnostics',
                                style: Theme.of(context).textTheme.titleLarge),
                          ),
                        ]),
                        const SizedBox(height: 12),
                        const Text(
                            'Expanded development telemetry stays on this device. Save report lets you choose where the JSON is stored. Common secrets and email addresses are redacted. Audio files are never recorded or included. Nothing is uploaded automatically.'),
                      ],
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.bug_report_outlined),
                  title: const Text('Crash records'),
                  subtitle: Text('$crashes locally stored'),
                  trailing: const Icon(Icons.lock_outline),
                ),
                ListTile(
                  leading: const Icon(Icons.timeline_rounded),
                  title: const Text('Diagnostic events'),
                  subtitle: Text('$events recent events stored locally · $droppedEvents older events rotated out'),
                ),
                ListTile(
                  leading: const Icon(Icons.graphic_eq_rounded),
                  title: const Text('Native audio underruns'),
                  subtitle: Text('$audioUnderruns underrun event batches captured from Media3'),
                ),
                ExpansionTile(
                  leading: const Icon(Icons.album_outlined),
                  title: const Text('DJ scratch pipeline'),
                  subtitle: Text(scratchSummary),
                  children: [
                    for (final entry in <(String, Map<String, Object?>)>[
                      ('Deck A', media3State?.scratchDiagnosticsA ?? const <String, Object?>{}),
                      ('Deck B', media3State?.scratchDiagnosticsB ?? const <String, Object?>{}),
                    ])
                      ListTile(
                        title: Text(entry.$1),
                        subtitle: SelectableText(_scratchDeckDetails(entry.$2)),
                        dense: true,
                      ),
                  ],
                ),
                ListTile(
                  leading: const Icon(Icons.multiline_chart_rounded),
                  title: const Text('Crossfade gain discontinuities'),
                  subtitle: Text('$gainDiscontinuities large gain-step events detected during fades'),
                ),
                ListTile(
                  leading: const Icon(Icons.repeat_rounded),
                  title: const Text('Repeat-mode activity'),
                  subtitle: Text('$repeatEvents repeat-mode request/completion events'),
                ),
                ListTile(
                  leading: const Icon(Icons.tune_rounded),
                  title: const Text('DSP analysis hints'),
                  subtitle: Text(
                    '$dspHintEvents applied/attempted · '
                    '$dspHintSkippedEvents skipped with reason',
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.psychology_outlined),
                  title: const Text('Intelligence stages'),
                  subtitle: Text('$intelStages distinct stages in summary'),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Icon(Icons.psychology_alt_outlined),
                          const SizedBox(width: 10),
                          Expanded(child: Text('Psychic specialist diagnostics',
                              style: Theme.of(context).textTheme.titleMedium)),
                        ]),
                        const SizedBox(height: 8),
                        Text(currentSong == null
                            ? 'Start a track to inspect its latest saved specialist report.'
                            : 'Current track: ${currentSong.title}'),
                        const SizedBox(height: 8),
                        if (currentSong != null)
                          FutureBuilder<Map<String, dynamic>?>(
                            future: _psychicReportFuture,
                            builder: (context, snapshot) {
                              if (snapshot.connectionState == ConnectionState.waiting) {
                                return const LinearProgressIndicator();
                              }
                              final report = snapshot.data;
                              if (report == null) {
                                return const Text('No saved Psychic report yet. Run DJ/library analysis for this track.');
                              }
                              final bass = report['bassCharacter'] is Map
                                  ? Map<String, dynamic>.from(report['bassCharacter'] as Map)
                                  : const <String, dynamic>{};
                              final rhythm = report['rhythmDiagnostics'] is Map
                                  ? Map<String, dynamic>.from(report['rhythmDiagnostics'] as Map)
                                  : const <String, dynamic>{};
                              final tonal = report['tonalDiagnostics'] is List
                                  ? (report['tonalDiagnostics'] as List).whereType<Map>().toList()
                                  : const <Map>[];
                              final tonalValid = tonal.where((item) => item['status'] == 'measured').length;
                              final bassStatus = bass['sufficientData'] == true
                                  ? 'derived report available'
                                  : 'insufficient support';
                              final rhythmStatus = rhythm['status']?.toString() ?? 'unavailable';
                              final tonalStatus = tonal.isEmpty
                                  ? 'unavailable'
                                  : '${tonalValid}/${tonal.length} sampled windows valid';
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Bass: ${bass['status'] ?? bassStatus}'),
                                  Text('Rhythm: $rhythmStatus'),
                                  Text('Tonal: $tonalStatus'),
                                  const SizedBox(height: 6),
                                  const Text('Spatial: research-only; not connected to playback or reported as a movement prediction.'),
                                  const SizedBox(height: 6),
                                  Text('These are independent diagnostic measurements, not validated perceptual predictions or playback controls.',
                                      style: Theme.of(context).textTheme.bodySmall),
                                ],
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.headphones_outlined),
                  title: const Text('DJ Mode handoffs'),
                  subtitle: Text(
                    'applied $djApplied · skipped $djSkips · failed $djFailures'
                    '${djHint.isEmpty ? '' : '\n$djHint'}',
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.feedback_outlined),
                  title: const Text('Saved feedback'),
                  subtitle: Text('$feedback feedback reports stored locally'),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.email_outlined),
                  title: const Text('Report a problem'),
                  subtitle: const Text(
                      'Open your email app with a Resonate report template.'),
                  onTap: _reportProblem,
                ),
                ListTile(
                  leading: const Icon(Icons.save_alt_rounded),
                  title: const Text('Save diagnostic report'),
                  subtitle: const Text(
                      'Choose the folder and filename with the Android Save As dialog.'),
                  onTap: _export,
                ),
                ListTile(
                  leading: const Icon(Icons.visibility_outlined),
                  title: const Text('What is collected?'),
                  subtitle: const Text(
                      'Expanded playback, Media3, DSP, DJ, app lifecycle and error telemetry. No audio files or microphone data.'),
                  onTap: _showWhatCollected,
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: const Text('Delete local diagnostics'),
                  subtitle: const Text(
                      'Remove stored crash records, diagnostic events and feedback.'),
                  onTap: _clear,
                ),
              ],
            ),
    );
  }
}
