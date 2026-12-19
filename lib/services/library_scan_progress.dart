/// Tracks unique logical library entries across MediaStore and SAF scan passes.
import '../models/song.dart';

class LibraryScanProgressCounter {
  final Set<String> _songIds = <String>{};
  int get uniqueCount => _songIds.length;

  /// Seeds progress from IDs committed by an earlier attempt of this scan.
  void addSongIds(Iterable<String> songIds) {
    for (final value in songIds) {
      final id = value.trim();
      if (id.isNotEmpty) _songIds.add(id);
    }
  }

  void addSongs(Iterable<Song> songs) {
    for (final song in songs) {
      final id = song.id.trim();
      if (id.isNotEmpty) _songIds.add(id);
    }
  }
}
