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

$tail