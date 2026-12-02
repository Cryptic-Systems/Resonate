import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/bluetooth_provider.dart';
import '../providers/intelligence_provider.dart';
import '../ui/resonate_glass.dart';
import '../modes/providers/mode_provider.dart';
import 'diagnostics_screen.dart';
import 'intelligence_settings_screen.dart';

/// Advanced configuration only. Everyday destinations live in the main drawer.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ResonateGlassScaffold(
        title: const Text('Advanced settings'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
          children: [
            const SizedBox(height: 8),
            Consumer<ModeProvider>(
              builder: (context, modes, _) => _section(
                context,
                'Intelligence',
                Icons.auto_awesome_rounded,
                [
                  if (!modes.policy.hideAdvancedSettingsEntry)
                    _item(context, 'Advanced Intelligence',
                        'Modes, consent, decision log and learning',
                        Icons.auto_awesome_rounded,
                        const IntelligenceSettingsScreen()),
                  ListTile(
                    leading: const Icon(Icons.restart_alt_rounded),
                    title: const Text('Reset learned feedback'),
                    subtitle: const Text(
                        'Clear recommendation feedback, not listening history'),
                    onTap: () => _confirm(
                      context,
                      'Reset Intelligence',
                      'Clear learned recommendation feedback?',
                      () => context
                          .read<IntelligenceProvider>()
                          .clearRecommendationFeedback(),
                    ),
                  ),
                ],
              ),
            ),
            _section(
              context,
              'Bluetooth & devices',
              Icons.bluetooth_audio_rounded,
              [
                _item(
                  context,
                  'Device controls',
                  'Media buttons, notification and connection behaviour',
                  Icons.settings_input_component_rounded,
                  const BluetoothSettingsScreen(),
                ),
              ],
            ),
            _section(
              context,
              'Privacy & diagnostics',
              Icons.lock_outline_rounded,
              [
                const ListTile(
                  leading: Icon(Icons.phone_android_rounded),
                  title: Text('Local-only learning'),
                  subtitle: Text(
                      'Intelligence uses on-device listening data.'),
                ),
                _item(
                  context,
                  'Privacy & diagnostics',
                  'Technical events, crash records, feedback and report export',
                  Icons.health_and_safety_rounded,
                  const DiagnosticsScreen(),
                ),
                _confirmItem(
                  context,
                  'Delete Intelligence history',
                  'Erase recommendation feedback',
                  Icons.delete_outline_rounded,
                  'Clear recommendation feedback now?',
                  Icons.delete_outline_rounded,
                  () => context
                      .read<IntelligenceProvider>()
                      .clearRecommendationFeedback(),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _section(
    BuildContext context,
    String title,
    IconData icon,
    List<Widget> children,
  ) =>
      ResonateGlassSection(
        title: title,
        icon: icon,
        initiallyExpanded: true,
        lightweight: true,
        children: children,
      );

  Widget _item(
    BuildContext context,
    String title,
    String subtitle,
    IconData icon,
    Widget screen,
  ) =>
      ResonateGlassTile(
        title: title,
        subtitle: subtitle,
        icon: icon,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => screen),
        ),
      );

  Widget _confirmItem(
    BuildContext context,
    String title,
    String subtitle,
    IconData icon,
    String text,
    IconData trailingIcon,
    Future<void> Function() action,
  ) =>
      ResonateGlassTile(
        title: title,
        subtitle: subtitle,
        icon: icon,
        trailing: Icon(trailingIcon),
        onTap: () => _confirm(context, title, text, action),
      );

  Future<void> _confirm(
    BuildContext context,
    String title,
    String text,
    Future<void> Function() action,
  ) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (yes == true) await action();
  }
}

class BluetoothSettingsScreen extends StatefulWidget {
  const BluetoothSettingsScreen({super.key});

  @override
  State<BluetoothSettingsScreen> createState() => _BluetoothSettingsScreenState();
}

class _BluetoothSettingsScreenState extends State<BluetoothSettingsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<BluetoothProvider>().refreshConnectedDevices();
    });
  }

  Future<void> _openAndroidNotificationSettings() async {
    try {
      await const MethodChannel('com.aetherion.resonate/media_store')
          .invokeMethod<bool>('openAppNotificationSettings');
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open Android notification settings: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ResonateGlassScaffold(
        title: const Text('Bluetooth & media controls'),
        body: Consumer<BluetoothProvider>(
          builder: (_, bt, __) => ListView(
            padding: const EdgeInsets.all(14),
            children: [
              ResonateGlassCard(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    'Control how Resonate responds to Bluetooth buttons, notifications and device connection changes.',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
              SwitchListTile.adaptive(title: const Text('Bluetooth controls'), subtitle: const Text('Accept play, pause, next and previous commands from connected devices.'), value: bt.isEnabled, onChanged: bt.toggleBluetooth),
              ListTile(
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('Android notification settings'),
                subtitle: const Text('Media3 owns the required playback notification. Manage its visibility and alerts in Android settings.'),
                trailing: const Icon(Icons.open_in_new_rounded),
                onTap: _openAndroidNotificationSettings,
              ),
              SwitchListTile.adaptive(title: const Text('Resume when device connects'), subtitle: const Text('Resume the previous session when a Bluetooth device connects.'), value: bt.resumeOnConnect, onChanged: bt.toggleResumeOnConnect),
              SwitchListTile.adaptive(title: const Text('Pause when device disconnects'), subtitle: const Text('Pause playback when the active Bluetooth device disconnects.'), value: bt.pauseOnDisconnect, onChanged: bt.togglePauseOnDisconnect),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.devices_other_rounded),
                title: const Text('Current device context'),
                subtitle: Text(
                  bt.bluetoothConnected
                      ? '${bt.connectedDeviceName}\n${bt.audioContextLabel} - ${bt.audioContextHint}'
                      : 'No device connected.\n${bt.audioContextHint}',
                ),
                isThreeLine: true,
              ),
              SwitchListTile.adaptive(
                title: const Text('Adjust exploration for context'),
                subtitle: Text(
                  bt.contextExplorationAdjust
                      ? 'Car/speaker nudge exploration (bias ${bt.explorationBias}).'
                      : 'Context classification only - no exploration change.',
                ),
                value: bt.contextExplorationAdjust,
                onChanged: bt.setContextExplorationAdjust,
              ),
              TextButton.icon(
                onPressed: () => bt.refreshConnectedDevices(),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh device detection'),
              ),
            ],
          ),
        ),
      );
}

class IntelligenceDetailScreen extends StatelessWidget {
  final String section;
  const IntelligenceDetailScreen({super.key, required this.section});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(section)),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 36),
          children: [
            Card(child: Padding(padding: const EdgeInsets.all(18), child: Text(_description(section), style: Theme.of(context).textTheme.bodyLarge))),
            const SizedBox(height: 10),
            if (section == 'Suggestions') const _SuggestionsControls(),
            if (section == 'Automatic queue') const _QueueControls(),
            if (section == 'Exploration') const _ExplorationControls(),
            if (section == 'Explanations') const _ExplanationControls(),
            if (section == 'Learning') const _LearningControls(),
            if (section == 'Session Intelligence') const _SessionControls(),
            const SizedBox(height: 18),
            OutlinedButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const IntelligenceSettingsScreen())), icon: const Icon(Icons.tune_rounded), label: const Text('Open all Intelligence settings')),
          ],
        ),
      );

  String _description(String s) => switch (s) {
        'Suggestions' => 'Suggestions are the lowest-authority Intelligence layer. Resonate can recommend tracks with a confidence score and a human-readable reason without taking playback control.',
        'Automatic queue' => 'Automatic queue prepares a small runway of likely next tracks. It does not replace the normal player when Intelligence is disabled.',
        'Exploration' => 'Exploration controls how aggressively Resonate moves beyond familiar listening. Higher values favor new or less-heard tracks.',
        'Explanations' => 'Explanations keep Intelligence understandable by showing why a recommendation was selected and how confident Resonate is.',
        'Learning' => 'Learning is continuous and local. Finishes, skips, replay behavior, recency and song-to-song choices become evidence over time; there is no artificial graduation shortcut.',
        'Session Intelligence' => 'Session Intelligence reads the current listening direction so recent artists, completions and skips can influence what feels right next.',
        _ => '',
      };
}

class _SuggestionsControls extends StatelessWidget {
  const _SuggestionsControls();
  @override
  Widget build(BuildContext c) => Consumer<IntelligenceProvider>(builder: (_, i, __) => Column(children: [
        SwitchListTile.adaptive(title: const Text('Intelligence suggestions'), subtitle: const Text('Allow local recommendations to appear on For You and Player.'), value: i.isEnabled, onChanged: i.setEnabled),
        const ListTile(title: Text('Confidence and explanations'), subtitle: Text('Tune these in Advanced Intelligence.')),
      ]));
}

class _QueueControls extends StatelessWidget {
  const _QueueControls();
  @override
  Widget build(BuildContext c) => Consumer<IntelligenceProvider>(builder: (_, i, __) => Column(children: [
        SwitchListTile.adaptive(title: const Text('Automatic queue'), subtitle: const Text('Keep likely next tracks prepared.'), value: true, onChanged: (_) => Navigator.push(c, MaterialPageRoute(builder: (_) => const IntelligenceSettingsScreen()))),
        ListTile(title: const Text('Authority'), subtitle: Text(i.isAutopilot ? 'Autopilot is allowed to choose when confidence is high.' : 'Current autonomy: ${i.autonomyLabel}')),
      ]));
}

class _ExplorationControls extends StatelessWidget {
  const _ExplorationControls();
  @override
  Widget build(BuildContext c) => const ListTile(title: Text('Exploration control'), subtitle: Text('Use Advanced Intelligence to set the exact exploration percentage. Changes apply to recommendation ranking.'));
}

class _ExplanationControls extends StatelessWidget {
  const _ExplanationControls();
  @override
  Widget build(BuildContext c) => const ListTile(title: Text('Show reasons'), subtitle: Text('Recommendation explanations can be enabled or disabled in Advanced Intelligence.'));
}

class _LearningControls extends StatelessWidget {
  const _LearningControls();
  @override
  Widget build(BuildContext c) => const Column(children: [
        ListTile(leading: Icon(Icons.school_rounded), title: Text('Learning is active while you listen'), subtitle: Text('Resonate learns from actual interaction signals over time.')),
        ListTile(leading: Icon(Icons.storage_rounded), title: Text('Local memory'), subtitle: Text('Learning stays on this device and remains independent from basic playback.')),
      ]);
}

class _SessionControls extends StatelessWidget {
  const _SessionControls();
  @override
  Widget build(BuildContext c) => const Column(children: [
        ListTile(leading: Icon(Icons.timeline_rounded), title: Text('Current-session signals'), subtitle: Text('Recent skips, completions, artists and transition choices can influence the next recommendation.')),
        ListTile(leading: Icon(Icons.refresh_rounded), title: Text('Continuous adaptation'), subtitle: Text('Session direction updates as the current listening session changes.')),
      ]);
}
