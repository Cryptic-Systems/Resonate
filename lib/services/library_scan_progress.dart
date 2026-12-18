/// Tracks unique logical library entries across MediaStore and SAF scan passes.
class LibraryScanProgressCounter {
  final Set<String> _songIds = <String>{};
  int get uniqueCount => _songIds.length;
  void addSongs(Iterable<dynamic> songs) {
    for (final song in songs) {
      final id = (song.id as String?)?.trim();
      if (id != null && id.isNotEmpty) _songIds.add(id);
    }
  }
}
