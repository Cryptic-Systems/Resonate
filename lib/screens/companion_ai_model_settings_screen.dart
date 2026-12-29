import 'package:flutter/material.dart';

import '../services/companion_model_settings_store.dart';
import '../ui/resonate_glass.dart';

/// Settings shell for the future model-backed Companion conversation.
///
/// Runtime availability remains false until a reviewed on-device runtime and
/// locally provisioned model package are available. Companion never uses network inference.
class CompanionAiModelSettingsScreen extends StatefulWidget {
  const CompanionAiModelSettingsScreen({super.key});

  @override
  State<CompanionAiModelSettingsScreen> createState() =>
      _CompanionAiModelSettingsScreenState();
}

class _CompanionAiModelSettingsScreenState
    extends State<CompanionAiModelSettingsScreen> {
  CompanionModelSettings? _settings;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settings = await CompanionModelSettingsStore.load();
    if (!mounted) return;
    setState(() => _settings = settings);
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    return ResonateGlassScaffold(
      title: const Text('Companion / AI Model'),
      body: settings == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
              children: [
                ResonateGlassCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.auto_awesome_rounded,
                              color: Theme.of(context).colorScheme.primary),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Model conversation is not configured',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Companion’s deterministic, on-device features continue to work. '
                        'Any future AI model must run entirely on this device. '
                        'Cloud inference and network model services are not supported.',
                      ),
                      const SizedBox(height: 12),
                      const Chip(
                        avatar: Icon(Icons.cloud_off_rounded, size: 18),
                        label: Text('Offline-only · no model installed'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                ResonateGlassSection(
                  title: 'Model availability',
                  icon: Icons.power_settings_new_rounded,
                  initiallyExpanded: true,
                  lightweight: true,
                  children: [
                    SwitchListTile.adaptive(
                      title: const Text('Enable AI model'),
                      subtitle: const Text(
                        'Unavailable until a compatible local runtime and model package are installed. '
                        'Default: off.',
                      ),
                      value: false,
                      onChanged: null,
                    ),
                    const ListTile(
                      leading: Icon(Icons.hub_outlined),
                      title: Text('On-device model'),
                      subtitle: Text('No compatible local model package is installed.'),
                    ),
                    const ListTile(
                      leading: Icon(Icons.wifi_off_rounded),
                      title: Text('Network access'),
                      subtitle: Text(
                        'Not used. No cloud inference, API calls, model downloads or remote fallback.',
                      ),
                    ),
                  ],
                ),
                ResonateGlassSection(
                  title: 'Privacy and context disclosure',
                  icon: Icons.shield_outlined,
                  initiallyExpanded: true,
                  lightweight: true,
                  children: [
                    const ListTile(
                      title: Text('Model request consent'),
                      subtitle: Text(
                        'A separate, explicit consent step will be required before '
                        'a user message is processed by the local model on this device.',
                      ),
                    ),
                    const ListTile(
                      title: Text('App context'),
                      subtitle: Text(
                        'Track metadata, playback state, mode, audio settings, timer '
                        'state, library counts, Intelligence state and session summary '
                        'will each require separate approval. All are off by default.',
                      ),
                    ),
                    const ListTile(
                      title: Text('Data handling'),
                      subtitle: Text(
                        'Prompts and approved context remain on this device and are never '
                        'transmitted. No audio, full library, paths, IDs, backups '
                        'or diagnostics are included in model prompts.',
                      ),
                    ),
                  ],
                ),
                ResonateGlassSection(
                  title: 'Conversation authority',
                  icon: Icons.tune_rounded,
                  initiallyExpanded: true,
                  lightweight: true,
                  children: [
                    const ListTile(
                      leading: Icon(Icons.lightbulb_outline_rounded),
                      title: Text('Suggest'),
                      subtitle: Text(
                        'The first model milestone is local, read-only text and clarification. '
                        'It receives no app-action capability.',
                      ),
                    ),
                    const ListTile(
                      leading: Icon(Icons.touch_app_outlined),
                      title: Text('Assist'),
                      subtitle: Text(
                        'Unavailable. Model-proposed actions remain rejected.',
                      ),
                    ),
                    const ListTile(
                      leading: Icon(Icons.smart_toy_outlined),
                      title: Text('Autonomous'),
                      subtitle: Text(
                        'Unavailable. No model-driven playback or settings changes.',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'These controls are independent of Local Intelligence, its learning '
                  'settings and its existing playback autonomy. Turning Local '
                  'Intelligence on does not enable an AI model or grant data consent.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
    );
  }
}
