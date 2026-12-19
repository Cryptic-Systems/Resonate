import 'package:flutter/material.dart';

import '../ui/resonate_glass.dart';
import 'audio_automation_settings_screen.dart';
import 'audio_leveling_settings_screen.dart';
import 'crossfade_screen.dart';
import 'dj_mode_settings_screen.dart';
import 'voice_feedback_settings_screen.dart';

/// Everyday playback configuration, separate from advanced system settings.
class PlaybackSettingsScreen extends StatelessWidget {
  const PlaybackSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ResonateGlassScaffold(
        title: const Text('Playback settings'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
          children: [
            const ResonateGlassCard(
              blurEnabled: false,
              child: Text(
                'Configure how Resonate plays, transitions and responds while you listen. Repeat One remains available directly on the Player.',
              ),
            ),
            const SizedBox(height: 10),
            _entry(
              context,
              'Crossfade',
              'Transition duration, curve and overlap behaviour',
              Icons.compare_arrows_rounded,
              const CrossfadeScreen(),
            ),
            _entry(
              context,
              'Automatic mixing',
              'Optional beat-aware transitions and harmonic blending',
              Icons.auto_awesome_rounded,
              const DjModeSettingsScreen(playerFacing: true),
            ),
            _entry(
              context,
              'Playback automation',
              'Audio focus, interruption response and pause/resume fade',
              Icons.settings_suggest_rounded,
              const AudioAutomationSettingsScreen(),
            ),
            _entry(
              context,
              'Voice feedback',
              'Choose whether Resonate speaks short event cues',
              Icons.record_voice_over_rounded,
              const VoiceFeedbackSettingsScreen(),
            ),
            _entry(
              context,
              'Audio leveling',
              'Analyze track loudness and review conservative gain',
              Icons.graphic_eq_rounded,
              const AudioLevelingSettingsScreen(),
            ),
          ],
        ),
      );

  Widget _entry(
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
          MaterialPageRoute<void>(builder: (_) => screen),
        ),
      );
}
