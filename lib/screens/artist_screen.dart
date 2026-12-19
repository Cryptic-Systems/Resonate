import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/song.dart';
import '../models/artist_insights.dart';
import '../services/database_helper.dart';

import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../ui/resonate_glass.dart';
import 'album_screen.dart';
import 'player_screen.dart';
import '../navigation/shell_nav.dart';

class ArtistScreen extends StatefulWidget {
  final String artist;

  const ArtistScreen({super.key, required this.artist});

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  late final Future<Map<String, dynamic>> _artistStats =
      DatabaseHelper().getArtistListeningStats(widget.artist);

  @override
  Widget build(BuildContext context) {
    final artist = widget.artist;
    return Consumer2<LibraryProvider, MusicProvider>(
      builder: (context, library, music, _) {
        final songs = library.allSongs
            .where((s) => s.artist == artist)
            .toList()
          ..sort((a, b) {
            final c = a.album.toLowerCase().compareTo(b.album.toLowerCase());
            if (c != 0) return c;
            return a.title.toLowerCase().compareTo(b.title.toLowerCase());
          });

        final albums = <String>{};
        for (final s in songs) {
          albums.add(s.album);
        }

        return ResonateGlassScaffold(
          title: Text(artist),
          body: songs.isEmpty
              ? const Center(child: Text('No tracks for this artist.'))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FutureBuilder<Map<String, dynamic>>(
                      future: _artistStats,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState == ConnectionState.waiting) {
                          return const Padding(
                            padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                            child: LinearProgressIndicator(),
                          );
                        }
                        final insights = ArtistInsights.fromStats(
                          snapshot.data ?? const {},
                          songs.length,
                        );
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                          child: Card(
                            elevation: 0,
                            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.insights_rounded, size: 19),
                                      const SizedBox(width: 8),
                                      const Expanded(child: Text('Resonate artist score', style: TextStyle(fontWeight: FontWeight.w700))),
                                      Tooltip(
                                        message: 'Based on recorded listening: 55% average completion, 25% non-skip rate and 20% library-track coverage. At least three listening events are required.',
                                        child: Icon(Icons.info_outline_rounded, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  if (insights.score == null)
                                    Text('Not enough listening history yet · ${insights.eventCount} event(s) recorded')
                                  else
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text('${insights.score}', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                                        const Padding(padding: EdgeInsets.only(bottom: 5), child: Text(' / 100')),
                                      ],
                                    ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 14,
                                    runSpacing: 8,
                                    children: [
                                      _ArtistMetric(label: 'Plays', value: '${insights.eventCount}'),
                                      _ArtistMetric(label: 'Completion', value: '${(insights.averageCompletion * 100).round()}%'),
                                      _ArtistMetric(label: 'Skip rate', value: '${(insights.skipRate * 100).round()}%'),
                                      _ArtistMetric(label: 'Tracks heard', value: '${insights.heardTracks}/${insights.libraryTracks}'),
                                      _ArtistMetric(label: 'Listening', value: _fmtLong(insights.listened)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${albums.length} album${albums.length == 1 ? '' : 's'} · ${songs.length} tracks',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () async {
                              await music.setShuffleEnabled(false);
                              await music.playSong(
                                songs.first,
                                queue: List<Song>.from(songs),
                                startIndex: 0,
                              );
                              if (context.mounted) {
                                openShellPlayer(context);
                              }
                            },
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Play'),
                          ),
                          const SizedBox(width: 6),
                          IconButton.filledTonal(
                            tooltip: 'Shuffle artist',
                            onPressed: () async {
                              final shuffled = List<Song>.from(songs)..shuffle();
                              await music.setShuffleEnabled(true);
                              await music.playSong(
                                shuffled.first,
                                queue: shuffled,
                                startIndex: 0,
                              );
                              if (context.mounted) {
                                openShellPlayer(context);
                              }
                            },
                            icon: const Icon(Icons.shuffle_rounded),
                          ),
                        ],
                      ),
                    ),
                    if (albums.length > 1) ...[
                      SizedBox(
                        height: 48,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          children: [
                            for (final album in albums)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ActionChip(
                                  label: Text(album),
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => AlbumScreen(
                                          album: album,
                                          artistHint: artist,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                    Expanded(
                      child: ListView.builder(
                        itemCount: songs.length,
                        itemBuilder: (_, i) {
                          final song = songs[i];
                          final current = music.currentSong?.id == song.id;
                          return ListTile(
                            selected: current,
                            leading: const Icon(Icons.music_note_rounded),
                            title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(song.album, maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: Text(_fmt(song.duration)),
                            onTap: () async {
                              await music.playSong(
                                song,
                                queue: List<Song>.from(songs),
                                startIndex: i,
                              );
                              if (context.mounted) {
                                openShellPlayer(context);
                              }
                            },
                            onLongPress: () async {
                              await HapticFeedback.mediumImpact();
                              final ok = await music.playNext(song);
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    ok
                                        ? 'Playing next: ${song.title}'
                                        : 'Could not queue next',
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  static String _fmtLong(Duration d) {
    if (d.inMilliseconds <= 0) return '—';
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    return hours > 0 ? '${hours}h ${minutes}m' : '${d.inMinutes}m';
  }

  static String _fmt(Duration d) {
    if (d.inMilliseconds <= 0) return '—';
    final m = d.inMinutes;
    final s = d.inSeconds.remainder(60);
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _ArtistMetric extends StatelessWidget {
  const _ArtistMetric({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(value, style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
      Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ],
  );
}
