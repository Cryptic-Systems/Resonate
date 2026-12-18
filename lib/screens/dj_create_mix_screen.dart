import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/playlist.dart';
import '../models/song.dart';
import '../providers/dj_mode_provider.dart';
import '../providers/library_provider.dart';
import '../providers/playlist_provider.dart';
import '../services/dj_session_coordinator.dart';
import 'dj_suggestion_mix_screen.dart';

class DjCreateMixScreen extends StatefulWidget {
  const DjCreateMixScreen({super.key});
  @override
  State<DjCreateMixScreen> createState() => _DjCreateMixScreenState();
}
class _DjCreateMixScreenState extends State<DjCreateMixScreen> {
  bool _busy = false;
  String? _busyPlaylist;
  Future<void> _create({required List<Song> songs, required DjSessionScope scope, required String label, String? scopeId}) async {
    if (!mounted) return;
    if (songs.length < 2) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a source with at least two available tracks.'))); return; }
    final dj = context.read<DjModeProvider>();
    await dj.ready;
    if (!mounted) return;
    if (!dj.isEnabled) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enable automatic mixing in DJ settings before creating a mix.'))); return; }
    final coordinator = DjSessionCoordinator(analysis: dj.analysis);
    final mix = await coordinator.create(songs: songs, scope: scope, scopeId: scopeId, policy: dj.policy);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => DjSuggestionMixScreen(initialMix: mix, coordinator: coordinator, scopeLabel: label)));
  }
  Future<void> _library() async {
    if (_busy) return;
    setState(() => _busy = true);
    try { final songs = context.read<LibraryProvider>().allSongs.where((s) => s.filePath.trim().isNotEmpty).toList(growable: false); await _create(songs: songs, scope: DjSessionScope.library, label: 'Music library'); }
    catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not create library mix: ' + error.toString()))); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _playlist(Playlist playlist) async {
    if (_busy || _busyPlaylist != null) return;
    setState(() => _busyPlaylist = playlist.id);
    try { final songs = (await context.read<PlaylistProvider>().songsFor(playlist.id)).where((s) => s.filePath.trim().isNotEmpty).toList(growable: false); await _create(songs: songs, scope: DjSessionScope.playlist, scopeId: playlist.id, label: playlist.name); }
    catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not prepare playlist: ' + error.toString()))); }
    finally { if (mounted) setState(() => _busyPlaylist = null); }
  }
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(appBar: AppBar(title: const Text('Create Mix')), body: Consumer2<LibraryProvider, PlaylistProvider>(builder: (context, library, playlists, _) {
      final count = library.allSongs.where((s) => s.filePath.trim().isNotEmpty).length;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('Choose your starting point', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text('Resonate will arrange the selected tracks and plan each adjacent transition. Your saved playlists and current playback queue remain unchanged.', style: theme.textTheme.bodyMedium),
        const SizedBox(height: 20),
        _CreateSourceTile(icon: Icons.library_music_rounded, title: 'Entire music library', subtitle: count.toString() + ' available tracks', busy: _busy, onTap: _busy || _busyPlaylist != null ? null : _library),
        const SizedBox(height: 24),
        Text('START FROM A PLAYLIST', style: theme.textTheme.labelLarge),
        const SizedBox(height: 10),
        if (playlists.isLoading && playlists.playlists.isEmpty) const Center(child: CircularProgressIndicator())
        else if (playlists.playlists.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('No saved playlists yet. Create one in your Library to use it as a focused mix source.')))
        else ...playlists.playlists.map((p) => Padding(padding: const EdgeInsets.only(bottom: 9), child: _CreateSourceTile(icon: Icons.queue_music_rounded, title: p.name, subtitle: p.description ?? 'Use this playlist as your mix source', busy: _busyPlaylist == p.id, onTap: _busy || _busyPlaylist != null ? null : () => _playlist(p))))
      ]);
    }));
  }
}
class _CreateSourceTile extends StatelessWidget {
  const _CreateSourceTile({required this.icon, required this.title, required this.subtitle, required this.busy, required this.onTap});
  final IconData icon; final String title; final String subtitle; final bool busy; final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Card(child: ListTile(leading: Icon(icon), title: Text(title), subtitle: Text(subtitle), trailing: busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.chevron_right_rounded), onTap: onTap));
}
