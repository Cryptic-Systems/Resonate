import 'dart:async';
import 'package:flutter/material.dart';
import '../services/mix_export_render_plan.dart';

class DjExportCenterScreen extends StatefulWidget {
  const DjExportCenterScreen({super.key});
  @override
  State<DjExportCenterScreen> createState() => _DjExportCenterScreenState();
}

class _DjExportCenterScreenState extends State<DjExportCenterScreen> {
  List<MixExportJobStatus> _jobs = const [];
  bool _loading = true;
  bool _refreshing = false;
  bool _refreshPending = false;
  String? _error;
  Timer? _refreshTimer;
  final Set<String> _cancelling = {};

  @override
  void initState() {
    super.initState();
    _refresh();
    _refreshTimer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    // A slow platform-channel read must not overlap the next polling tick.
    // Coalesce any refresh requested while one is active into one follow-up.
    if (_refreshing) {
      _refreshPending = true;
      return;
    }
    _refreshing = true;
    try {
      final jobs = await MixExportRenderPlanBridge.listStatuses();
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    } finally {
      _refreshing = false;
      if (_refreshPending && mounted) {
        _refreshPending = false;
        unawaited(_refresh());
      }
    }
  }

  Future<void> _cancel(MixExportJobStatus job) async {
    if (_cancelling.contains(job.jobId)) return;
    setState(() => _cancelling.add(job.jobId));
    try {
      await MixExportRenderPlanBridge.cancel(job.jobId);
      await _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not cancel export: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _cancelling.remove(job.jobId));
    }
  }

  String _label(String status) => switch (status) {
        'queued' => 'Queued',
        'running' => 'Rendering',
        'paused' => 'Paused',
        'publishing' => 'Saving to Music',
        'cancel_requested' => 'Cancelling',
        'cancelled' => 'Cancelled',
        'completed' => 'Completed',
        'failed' => 'Failed',
        _ => 'Unknown',
      };

  bool _inProgress(String status) => const {
        'queued',
        'running',
        'paused',
        'publishing',
        'cancel_requested',
      }.contains(status);

  bool _canCancel(String status) =>
      const {'queued', 'running', 'paused'}.contains(status);

  String? _createdLabel(BuildContext context, int epochMs) {
    if (epochMs <= 0) return null;
    final created = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatMediumDate(created);
    final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(created));
    return 'Created $date at $time';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = _jobs.where((job) => _inProgress(job.status)).toList();
    final history = _jobs.where((job) => !_inProgress(job.status)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Export Center'),
        actions: [
          IconButton(
            tooltip: 'Refresh exports',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Text(
              'Your mix exports',
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              'Exports continue in the background. Progress and outcomes are read from durable Android job records.',
              style: theme.textTheme.bodyMedium,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                'Could not refresh export history: $_error',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 22),
            _heading(context, 'IN PROGRESS', active.length),
            if (active.isEmpty)
              _empty(context, 'No active exports.')
            else
              ...active.map((job) => _card(context, job)),
            const SizedBox(height: 22),
            _heading(context, 'HISTORY', history.length),
            if (_loading && _jobs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (history.isEmpty)
              _empty(context, 'Completed, cancelled and failed exports will appear here.')
            else
              ...history.map((job) => _card(context, job)),
          ],
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, String title, int count) => Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Row(
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: .8,
                  ),
            ),
            const Spacer(),
            Text('$count', style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      );

  Widget _empty(BuildContext context, String message) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(message),
        ),
      );

  Widget _card(BuildContext context, MixExportJobStatus job) {
    final theme = Theme.of(context);
    final isActive = _inProgress(job.status);
    final progress = job.progress;
    final title = job.displayName?.trim().isNotEmpty == true
        ? job.displayName!
        : 'DJ mix export';
    final createdLabel = _createdLabel(context, job.createdAtEpochMs);
    final progressText = job.totalFrames > 0
        ? '${(progress * 100).round()}% • ${job.renderedFrames} / ${job.totalFrames} frames'
        : job.status == 'queued'
            ? 'Waiting for a worker'
            : _label(job.status);

    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  job.status == 'completed'
                      ? Icons.check_circle_rounded
                      : job.status == 'failed'
                          ? Icons.error_outline_rounded
                          : job.status == 'cancelled'
                              ? Icons.cancel_outlined
                              : Icons.graphic_eq_rounded,
                  color: job.status == 'failed'
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(_label(job.status), style: theme.textTheme.bodySmall),
                      if (createdLabel != null)
                        Text(createdLabel, style: theme.textTheme.labelSmall),
                    ],
                  ),
                ),
                if (_canCancel(job.status) || job.status == 'cancel_requested')
                  TextButton(
                    onPressed: !_canCancel(job.status) ||
                            _cancelling.contains(job.jobId)
                        ? null
                        : () => _cancel(job),
                    child: _cancelling.contains(job.jobId)
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Cancel'),
                  ),
              ],
            ),
            if (isActive) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: job.totalFrames > 0 ? progress : null,
              ),
            ],
            const SizedBox(height: 7),
            Text(progressText, style: theme.textTheme.labelSmall),
            if (job.detail?.trim().isNotEmpty == true) ...[
              const SizedBox(height: 7),
              Text(job.detail!, style: theme.textTheme.bodySmall),
            ],
            if (job.status == 'completed' && job.outputUri?.isNotEmpty == true) ...[
              const SizedBox(height: 7),
              Text(
                'Saved to Music/Resonate',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
