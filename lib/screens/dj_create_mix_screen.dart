import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/playlist.dart';
import '../models/song.dart';
import '../providers/dj_mode_provider.dart';
import '../providers/library_provider.dart';
import '../providers/playlist_provider.dart';
import '../services/dj_session_coordinator.dart';
import '../services/mix_project_repository.dart';
import 'dj_manual_mix_screen.dart';
import 'dj_my_mixes_screen.dart';
import 'dj_suggestion_mix_screen.dart';

class DjCreateMixScreen extends StatefulWidget {
  const DjCreateMixScreen({super.key});

  @override
  State<DjCreateMixScreen> createState() => _DjCreateMixScreenState();
}

class _DjCreateMixScreenState extends State<DjCreateMixScreen> {
  bool _busy = false;
  String? _busyPlaylist;

  Future<void> _openManual() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DjManualMixScreen()),
    );
  }

  Future<void> _openSaved() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DjMyMixesScreen()),
    );
  }

  Future<void> _create({
    required List<Song> songs,
    required DjSessionScope scope,
    required String label,
    String? scopeId,
  }) async {
    if (!mounted) return;
    if (songs.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a source with at least two available tracks.')),
      );
      return;
    }
    final dj = context.read<DjModeProvider>();
    await dj.ready;
    if (!mounted) return;
    if (!dj.isEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enable automatic mixing in DJ settings before creating an automatic mix.')),
      );
      return;
    }
    final coordinator = DjSessionCoordinator(analysis: dj.analysis);
    final mix = await coordinator.create(
      songs: songs,
      scope: scope,
      scopeId: scopeId,
      policy: dj.policy,
    );
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DjSuggestionMixScreen(
          initialMix: mix,
          coordinator: coordinator,
          scopeLabel: label,
        ),
      ),
    );
  }

  Future<void> _library() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final songs = context.read<LibraryProvider>().allSongs
          .where((song) => song.filePath.trim().isNotEmpty && song.duration.inMilliseconds > 0)
          .toList(growable: false);
      await _create(songs: songs, scope: DjSessionScope.library, label: 'Music library');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create library mix: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playlist(Playlist playlist) async {
    if (_busy || _busyPlaylist != null) return;
    setState(() => _busyPlaylist = playlist.id);
    try {
      final songs = (await context.read<PlaylistProvider>().songsFor(playlist.id))
          .where((song) => song.filePath.trim().isNotEmpty && song.duration.inMilliseconds > 0)
          .toList(growable: false);
      await _create(
        songs: songs,
        scope: DjSessionScope.playlist,
        scopeId: playlist.id,
        label: playlist.name,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not prepare playlist: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyPlaylist = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Create Mix')),
      body: Consumer2<LibraryProvider, PlaylistProvider>(
        builder: (context, library, playlists, _) {
          final count = library.allSongs.where((song) =>
              song.filePath.trim().isNotEmpty && song.duration.inMilliseconds > 0).length;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Choose how you want to create',
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                'Build every decision yourself, or let Resonate propose an arrangement for you to review. Both workflows save separately from your playlists and playback queue.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 18),
              _CreateSourceTile(
                icon: Icons.queue_music_rounded,
                title: 'Manual Mix',
                subtitle: 'Choose tracks, set their order and save an editable draft. Works with automatic mixing turned off.',
                busy: false,
                onTap: _openManual,
              ),
              const SizedBox(height: 9),
              _CreateSourceTile(
                icon: Icons.folder_open_rounded,
                title: 'My Mixes',
                subtitle: 'Reopen and continue editing saved mix projects.',
                busy: false,
                onTap: _openSaved,
              ),
              const SizedBox(height: 24),
              Text('AUTOMATIC MIX', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Text(
                'Resonate analyzes the selected source and proposes a sequence with transition guidance. Automatic mixing must be enabled in DJ settings.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _CreateSourceTile(
                icon: Icons.library_music_rounded,
                title: 'Entire music library',
                subtitle: '$count playable tracks',
                busy: _busy,
                onTap: _busy || _busyPlaylist != null ? null : _library,
              ),
              const SizedBox(height: 24),
              Text('START FROM A PLAYLIST', style: theme.textTheme.labelLarge),
              const SizedBox(height: 10),
              if (playlists.isLoading && playlists.playlists.isEmpty)
                const Center(child: CircularProgressIndicator())
              else if (playlists.playlists.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(18),
                    child: Text('No saved playlists yet. Create one in your Library to use it as an automatic mix source.'),
                  ),
                )
              else
                ...playlists.playlists.map((playlist) => Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: _CreateSourceTile(
                    icon: Icons.queue_music_rounded,
                    title: playlist.name,
                    subtitle: playlist.description ?? 'Use this playlist as your automatic mix source',
                    busy: _busyPlaylist == playlist.id,
                    onTap: _busy || _busyPlaylist != null ? null : () => _playlist(playlist),
                  ),
                )),
            ],
          );
        },
      ),
    );
  }
}

class _CreateSourceTile extends StatelessWidget {
  const _CreateSourceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.busy,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: busy
          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    ),
  );
}
