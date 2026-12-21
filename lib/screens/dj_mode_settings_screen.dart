import 'package:flutter/material.dart';
import '../ui/resonate_glass.dart';
import 'package:provider/provider.dart';

import '../providers/dj_mode_provider.dart';
import '../dj_engine/core/dj_policy.dart';
import '../services/dj_sfx_selection_policy.dart';
import 'dj_transition_studio_screen.dart';
import 'dj_workspace_screen.dart';

/// Settings surface for optional DJ Mode (Intelligence-style master switch).
class DjModeSettingsScreen extends StatelessWidget {
  const DjModeSettingsScreen({super.key, this.playerFacing = false});

  /// Player exposes automatic-mix preferences, never DJ Workspace or Console routes.
  final bool playerFacing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return ResonateGlassScaffold(
      title: Text(playerFacing ? 'Automatic mixing' : 'DJ Mode'),
      body: Consumer<DjModeProvider>(
        builder: (context, dj, _) {
          final on = dj.isEnabled;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              Text(
                playerFacing ? 'Automatic transitions' : 'DJ transitions',
                style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                playerFacing
                    ? 'Optional beat-aware handoffs and harmonic blending on top of your normal crossfade. Resonate Player keeps control of playback; these settings only shape its automatic transitions.'
                    : 'Optional beat-aware handoffs, harmonic leans, and transition colour '
                        'on top of crossfade. When off, Resonate is a normal offline player — nothing blocked.',
                style: text.bodyMedium,
              ),
              const SizedBox(height: 20),
              ResonateGlassCard(
                margin: EdgeInsets.zero,
                padding: EdgeInsets.zero,
                child: SwitchListTile.adaptive(
                  contentPadding: const EdgeInsets.fromLTRB(18, 8, 14, 8),
                  secondary: Icon(
                    Icons.headphones_rounded,
                    color: on ? scheme.primary : null,
                  ),
                  title: Text(
                    playerFacing ? 'Automatic mixing' : 'DJ Mode',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    on
                        ? 'Active — sub-features below may apply during transitions'
                        : 'Completely inactive; normal playback continues',
                  ),
                  value: on,
                  onChanged: dj.setEnabled,
                ),
              ),
              const SizedBox(height: 24),
              if (!playerFacing) ...[
              ResonateGlassCard(
                margin: EdgeInsets.zero,
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: Icon(Icons.graphic_eq_rounded, color: scheme.primary),
                  title: const Text('Open DJ Workspace', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Live session overview, transition preparation and DJ set planning.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DjWorkspaceScreen()),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              ResonateGlassCard(
                margin: EdgeInsets.zero,
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: Icon(Icons.tune_rounded, color: scheme.primary),
                  title: const Text('DJ Transition Studio', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Compare track pairs, edit Mix-In / Mix-Out cues and inspect transition recommendations.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DjTransitionStudioScreen()),
                  ),
                ),
              ),
              ],
              const SizedBox(height: 18),
              Text(
                'Features',
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              _aggressivenessCard(context, dj, on, mixing: true),
              const SizedBox(height: 10),
              _aggressivenessCard(context, dj, on, mixing: false),
              const SizedBox(height: 12),
              _minConfidenceCard(context, dj, on),
              const SizedBox(height: 16),
              _prefTile(
                context,
                enabled: on,
                title: 'Beat-aware handoff',
                subtitle:
                    'Start the next track on a beat of the current one when BPMs are close.',
                value: dj.beatAlign,
                onChanged: on ? dj.setBeatAlign : null,
              ),
              _prefTile(
                context,
                enabled: on,
                title: 'Tempo match',
                subtitle:
                    'Time-stretch during crossfade so tempos lock when BPMs differ (within max stretch).',
                value: dj.tempoMatch,
                onChanged: on ? dj.setTempoMatch : null,
              ),
              _prefTile(
                context,
                enabled: on,
                title: 'Harmonic mix',
                subtitle:
                    'Soft Camelot-key bias when Intelligence picks the next track (never a hard filter).',
                value: dj.harmonicMix,
                onChanged: on ? dj.setHarmonicMix : null,
              ),
              const SizedBox(height: 8),
              Opacity(
                opacity: on ? 1 : 0.45,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Max tempo stretch'),
                  subtitle: Text(
                    on
                        ? '±${dj.maxStretchPercent}% (DJ tempo matching is capped at 6%)'
                        : 'Enable DJ Mode to adjust',
                  ),
                  trailing: Text('${dj.maxStretchPercent}%'),
                ),
              ),
              if (on)
                Slider(
                  value: dj.maxStretchPercent.toDouble(),
                  min: 3,
                  max: 6,
                  divisions: 3,
                  label: '±${dj.maxStretchPercent}%',
                  onChanged: (v) => dj.setMaxStretchPercent(v.round()),
                ),
              const SizedBox(height: 12),
              _prefTile(
                context,
                enabled: on,
                title: 'Transition SFX',
                subtitle:
                    'Use short sound effects and transition processing when they support the handoff. Effects are restored after the transition.',
                value: dj.transitionSfx,
                onChanged: on ? dj.setTransitionSfx : null,
              ),
              const SizedBox(height: 10),
              ResonateGlassCard(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Automatic SFX personality', style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(dj.sfxPersonality.description, style: text.bodySmall),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<DjSfxPersonality>(
                      value: dj.sfxPersonality,
                      decoration: const InputDecoration(labelText: 'Sound selection style', border: OutlineInputBorder()),
                      items: [
                        for (final personality in DjSfxPersonality.values)
                          DropdownMenuItem(value: personality, child: Text(personality.label)),
                      ],
                      onChanged: on ? (value) { if (value != null) dj.setSfxPersonality(value); } : null,
                    ),
                  ],
                ),
              ),
              ResonateGlassCard(
                margin: EdgeInsets.zero,
                padding: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Library scans and waveform work run in small batches while Resonate is open and playback is idle. They pause when music starts or the app backgrounds, then resume when you return. A small deck-priority analysis may run during foreground playback; no DJ analysis is kept alive in the background.',
                    style: text.bodySmall,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              ResonateGlassCard(
                margin: EdgeInsets.zero,
                padding: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Mixing personality and effects behaviour are independent. Safe is conservative, '
                    'Balanced adapts to the music, and Musical allows more expressive '
                    'choices. Min confidence still protects uncertain transitions; '
                    'normal playback continues whenever analysis is unavailable.',
                    style: text.bodySmall,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: dj.stopLibraryAnalysis,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('Stop current library analysis'),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  'Stopping takes effect safely after the current track analysis finishes. Playback is not interrupted.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _aggressivenessCard(
    BuildContext context,
    DjModeProvider dj,
    bool on, {
    required bool mixing,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return ResonateGlassCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            mixing ? 'Mixing personality' : 'Scratching & DJ effects',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            mixing
                ? switch (dj.mixingAggressiveness) {
                    DjAggressiveness.safe => 'Conservative transitions with stricter confidence and risk gates.',
                    DjAggressiveness.balanced => 'Adaptive transition choices, balancing musical flow and safety.',
                    DjAggressiveness.musical => 'More expressive phrase and energy-led transitions when analysis supports them.',
                  }
                : switch (dj.effectsAggressiveness) {
                    DjAggressiveness.safe => 'Effects are rare and restrained; prioritise clean blends.',
                    DjAggressiveness.balanced => 'Use effects situationally when they support the transition.',
                    DjAggressiveness.musical => 'Allow more creative scratches and performance effects when they fit.',
                  },
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          IgnorePointer(
            ignoring: !on,
            child: Opacity(
              opacity: on ? 1 : 0.45,
              child: SegmentedButton<DjAggressiveness>(
                segments: [
                  for (final a in DjAggressiveness.values)
                    ButtonSegment(
                      value: a,
                      label: Text(a.label),
                    ),
                ],
                selected: {mixing ? dj.mixingAggressiveness : dj.effectsAggressiveness},
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) {
                    if (mixing) {
                      dj.setMixingAggressiveness(s.first);
                    } else {
                      dj.setEffectsAggressiveness(s.first);
                    }
                  }
                },
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return scheme.onPrimary;
                    }
                    return null;
                  }),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _minConfidenceCard(
    BuildContext context,
    DjModeProvider dj,
    bool on,
  ) {
    final pct = (dj.minConfidence * 100).round();
    return ResonateGlassCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Min confidence',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              'Skip fancy transitions below $pct%. Safe crossfade still works.',
            ),
            trailing: Text(
              '$pct%',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          Slider(
            value: dj.minConfidence.clamp(0.20, 0.80),
            min: 0.20,
            max: 0.80,
            divisions: 12,
            label: '$pct%',
            onChanged: on ? (v) => dj.setMinConfidence(v) : null,
          ),
        ],
      ),
    );
  }

  Widget _prefTile(
    BuildContext context, {
    required bool enabled,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(subtitle),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}
