import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/song.dart';
import 'package:resonate/services/library_scan_progress.dart';

void main() {
  Song song(String id) => Song(
    id: id, title: id, artist: 'Artist', album: 'Album', filePath: id,
    duration: const Duration(minutes: 3), dateAdded: DateTime(2026),
  );

  test('counts a MediaStore item and canonical SAF rediscovery once', () {
    final progress = LibraryScanProgressCounter();
    progress.addSongs([song('content://media/external/audio/media/42')]);
    progress.addSongs([song('content://media/external/audio/media/42')]);
    expect(progress.uniqueCount, 1);
  });

  test('counts distinct tracks across MediaStore and SAF batches', () {
    final progress = LibraryScanProgressCounter();
    progress.addSongs([song('media-1'), song('media-2')]);
    progress.addSongs([song('media-2'), song('saf-only-3')]);
    expect(progress.uniqueCount, 3);
  });
}
