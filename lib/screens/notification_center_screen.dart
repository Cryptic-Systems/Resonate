import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../modes/models/driving_intent.dart';
import '../modes/models/resonate_mode.dart';
import '../modes/providers/mode_provider.dart';
import '../providers/dj_mode_provider.dart';
import '../providers/library_provider.dart';
import '../ui/resonate_glass.dart';

/// In-app inbox for Driving-context events. Android playback controls are
/// published independently by the Media3 media-session service.
class NotificationCenterScreen extends StatelessWidget {
  const NotificationCenterScreen({super.key});

  String _message(DrivingIntentType type) {
    switch (type) {
      case DrivingIntentType.carContextDetected:
        return 'Car connection detected';
      case DrivingIntentType.carContextLost:
        return 'Car connection ended';
      case DrivingIntentType.suggestDriving:
        return 'Driving Mode is available';
      case DrivingIntentType.drivingActive:
        return 'Driving Mode activated';
      case DrivingIntentType.drivingInactive:
        return 'Driving Mode deactivated';
    }
  }

  IconData _icon(DrivingIntentType type) {
    switch (type) {
      case DrivingIntentType.carContextDetected:
      case DrivingIntentType.carContextLost:
        return Icons.directions_car_rounded;
      case DrivingIntentType.suggestDriving:
        return Icons.lightbulb_outline_rounded;
      case DrivingIntentType.drivingActive:
      case DrivingIntentType.drivingInactive:
        return Icons.route_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: SafeArea(
        child: Consumer3<ModeProvider, DjModeProvider, LibraryProvider>(
          builder: (context, modes, dj, library, _) {
            final alerts = modes.lastDrivingIntents.reversed.toList(growable: false);
            final analysisTitle = dj.isLibraryAnalysisRunning
                ? 'DJ analysis is running'
                : dj.isAnalysisPausedForBackground
                    ? 'DJ analysis paused in background'
                    : dj.isAnalysisPausedForPlayback
                        ? 'DJ analysis paused during playback'
                        : 'DJ analysis waiting for an idle window';
            final analysisDetail = dj.isLibraryAnalysisRunning
                ? '${dj.analysisScanned} tracks checked · ${dj.analysisUpdated} improved · ${dj.analysisFailed} failed'
                : dj.isAnalysisPausedForBackground
                    ? 'Completed track results are saved. Analysis resumes in bounded batches when Resonate returns and playback is idle.'
                    : dj.isAnalysisPausedForPlayback
                        ? 'Completed track results are saved. Analysis resumes during the next idle playback window.'
                        : 'Library analysis runs in small batches while Resonate is open and playback is idle.';
            final libraryTitle = library.isScanning
                ? 'Library scan is active'
                : library.scanError != null
                    ? 'Library scan needs attention'
                    : 'Library scan is idle';
            final libraryDetail = library.scanError ??
                (library.isScanning
                    ? 'Discovering audio files and updating the library.'
                    : 'No library scan is currently running.');
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text('CURRENT APP ACTIVITY', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                ResonateGlassCard(
                  blurEnabled: false,
                  margin: EdgeInsets.zero,
                  padding: const EdgeInsets.all(14),
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      library.isScanning
                          ? Icons.sync_rounded
                          : library.scanError != null
                              ? Icons.error_outline_rounded
                              : Icons.library_music_outlined,
                      color: library.scanError != null
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                    ),
                    title: Text(libraryTitle),
                    subtitle: Text(libraryDetail),
                    trailing: library.isScanning
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 8),
                ResonateGlassCard(
                  blurEnabled: false,
                  margin: EdgeInsets.zero,
                  padding: const EdgeInsets.all(14),
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      dj.isLibraryAnalysisRunning
                          ? Icons.analytics_rounded
                          : (dj.isAnalysisPausedForBackground || dj.isAnalysisPausedForPlayback)
                              ? Icons.pause_circle_outline_rounded
                              : Icons.auto_awesome_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    title: Text(analysisTitle),
                    subtitle: Text(analysisDetail),
                    trailing: dj.isLibraryAnalysisRunning
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 18),
                ResonateGlassCard(
                  blurEnabled: false,
                  margin: EdgeInsets.zero,
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(
                        modes.drivingContextActive
                            ? Icons.directions_car_filled_rounded
                            : Icons.notifications_active_outlined,
                        size: 28,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              modes.drivingContextActive
                                  ? 'Car context detected'
                                  : 'No active car context',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'This inbox currently records Driving-context events received during this app session.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Text('RECENT DRIVING ALERTS', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                if (alerts.isEmpty)
                  ResonateGlassCard(
                    blurEnabled: false,
                    margin: EdgeInsets.zero,
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                    child: Column(
                      children: [
                        Icon(Icons.notifications_none_rounded,
                            size: 38, color: theme.colorScheme.onSurfaceVariant),
                        const SizedBox(height: 10),
                        Text('You’re all caught up',
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: 6),
                        Text(
                          'Car detection and Driving Mode events will appear here when Resonate receives them.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ...alerts.map((alert) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ResonateGlassCard(
                          blurEnabled: false,
                          margin: EdgeInsets.zero,
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            leading: Icon(_icon(alert.type),
                                color: theme.colorScheme.primary),
                            title: Text(_message(alert.type)),
                            subtitle: Text(
                              '${alert.mode.label} · ${alert.at.toLocal().toString().substring(0, 16)}',
                            ),
                          ),
                        ),
                      )),
                const SizedBox(height: 12),
                Text(
                  'Playback controls appear in Android’s notification shade while a media session is active. Manage their visibility in Settings → Bluetooth & media controls.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
