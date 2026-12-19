import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/listening_event.dart';
import '../models/song.dart';
import '../services/database_helper.dart';

class ListeningHistoryItem {
  final ListeningEvent event;
  final Song? song;
  const ListeningHistoryItem({required this.event, required this.song});
}

class ListeningHistoryProvider extends ChangeNotifier {
  final DatabaseHelper _db = DatabaseHelper();
  List<ListeningHistoryItem> _items = const [];
  Map<String, dynamic> _stats = const {};
  bool _loading = false;

  List<ListeningHistoryItem> get items => List.unmodifiable(_items);
  Map<String, dynamic> get stats => Map.unmodifiable(_stats);
  bool get isLoading => _loading;

  ListeningHistoryProvider() {
    DatabaseHelper.restoreGeneration.addListener(_onDatabaseRestored);
    load();
  }

  void _onDatabaseRestored() {
    unawaited(load());
  }

  bool _reloadRequested = false;
  bool _disposed = false;

  Future<void> load() async {
    // Coalesce concurrent requests. A restore notification can arrive while an
    // initial screen load is still in flight; in that case run one more read
    // after the first completes so the newest database generation wins.
    if (_loading) {
      _reloadRequested = true;
      return;
    }
    _loading = true;
    notifyListeners();
    try {
      do {
        _reloadRequested = false;
        final events = await _db.getListeningHistory(limit: 200);
        final songs = await _db.getAllSongs();
        final byId = {for (final song in songs) song.id: song};
        final items = events
            .map((event) => ListeningHistoryItem(
                  event: event,
                  song: byId[event.songId],
                ))
            .toList();
        final stats = await _db.getListeningHistoryStatistics();
        if (_disposed) return;
        _items = items;
        _stats = stats;
      } while (_reloadRequested && !_disposed);
    } finally {
      _loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    DatabaseHelper.restoreGeneration.removeListener(_onDatabaseRestored);
    super.dispose();
  }

  Future<void> clearHistory() async {
    await _db.clearListeningHistory();
    _items = const [];
    _stats = await _db.getListeningHistoryStatistics();
    notifyListeners();
  }
}