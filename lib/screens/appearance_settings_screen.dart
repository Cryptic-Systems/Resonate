import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/theme_provider.dart';
import '../ui/resonate_glass.dart';
import 'audio_visualization_settings_screen.dart';

class AppearanceSettingsScreen extends StatelessWidget {
  const AppearanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ResonateGlassScaffold(
        title: const Text('Appearance'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
          children: [
            ResonateGlassCard(
              blurEnabled: false,
              child: Consumer<ThemeProvider>(
                builder: (_, theme, __) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Theme'),
                    const SizedBox(height: 4),
                    Text(
                      theme.useSystemTheme
                          ? 'Following system appearance'
                          : theme.isDarkMode
                              ? 'Dark theme selected'
                              : 'Light theme selected',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    RadioGroup<String>(
                      groupValue: theme.useSystemTheme
                          ? 'system'
                          : theme.isDarkMode
                              ? 'dark'
                              : 'light',
                      onChanged: (value) async {
                        if (value == null) return;
                        if (value == 'system') {
                          await theme.toggleSystemTheme(true);
                        } else {
                          if (theme.useSystemTheme) {
                            await theme.toggleSystemTheme(false);
                          }
                          final wantsDark = value == 'dark';
                          if (theme.isDarkMode != wantsDark) {
                            await theme.toggleTheme();
                          }
                        }
                      },
                      child: const Column(
                        children: [
                          RadioListTile<String>(
                            value: 'system',
                            title: Text('System default'),
                            contentPadding: EdgeInsets.zero,
                          ),
                          RadioListTile<String>(
                            value: 'light',
                            title: Text('Light'),
                            contentPadding: EdgeInsets.zero,
                          ),
                          RadioListTile<String>(
                            value: 'dark',
                            title: Text('Dark'),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.contrast_rounded),
                      title: const Text('Pure black (OLED)'),
                      subtitle: const Text(
                          'Use true black backgrounds in dark mode'),
                      value: theme.pureBlack,
                      onChanged: (theme.isDarkMode || theme.useSystemTheme)
                          ? theme.setPureBlack
                          : null,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            ResonateGlassTile(
              title: 'Visualization & Orb',
              subtitle:
                  'Live spectrum, audio response, motion and overlay shape',
              icon: Icons.graphic_eq_rounded,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const AudioVisualizationSettingsScreen(),
                ),
              ),
            ),
          ],
        ),
      );
}
