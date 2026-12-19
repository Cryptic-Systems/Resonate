import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import '../models/song.dart';
import '../services/database_helper.dart';
import '../services/audio_file_service.dart';
import '../services/library_visibility_store.dart';
import '../services/backup_change_tracker.dart';
import '../services/task_notification_service.dart';
import '../services/library_scan_progress.dart';

class LibraryProvider extends ChangeNotifier {
  final DatabaseHelper _db = DatabaseHelper();
  final LibraryVisibilityStore _visibility = LibraryVisibilityStore.instance;
  List<Song> _allSongs = [];
  List<Song> _filteredSongs = [];
  List<Song> _favoriteSongs = [];
  String _sortBy = 'title';
  String _filterBy = 'all';
  String _searchQuery = '';
  Map<String, dynamic> _statistics = {};
  bool _isInitialized = false;
  bool _isScanning = false;
  String? _scanError;
  bool _disposed = false;
  bool _autoScanEnabled = true;
  int _minimumScanDurationMs = 30000;
  Set<String>? _restrictedSongIds;
  List<Song> get allSongs => _allSongs;
  List<Song> get filteredSongs => _filteredSongs;
  List<Song> get favoriteSongs => _favoriteSongs;
  String get sortBy => _sortBy;
  String get filterBy => _filterBy;
  String get searchQuery => _searchQuery;
  Map<String, dynamic> get statistics => _statistics;
  bool get isInitialized => _isInitialized;
  bool get isScanning => _isScanning;
  String? get scanError => _scanError;
  bool get autoScanEnabled => _autoScanEnabled;
  int get minimumScanDurationMs => _minimumScanDurationMs;
  bool isFavoriteSync(String songId) => _favoriteSongs.any((song) => song.id == songId);

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  LibraryProvider() {
    _visibility.addListener(_onVisibilityChanged);
    DatabaseHelper.restoreGeneration.addListener(_onDatabaseRestored);
    _initializeLibraryAsync();
  }

  void _onDatabaseRestored() {
    unawaitedRefresh();
  }

  void _onVisibilityChanged() {
    final next = _visibility.restrictedSongIds;
    final changed = !_sameSet(_restrictedSongIds, next);
    if (!changed) return;
    _restrictedSongIds = next;
    unawaitedRefresh();
  }

  Future<void> unawaitedRefresh() async {
    try {
      await loadAllSongs();
      await loadFavoriteSongs();
      await loadStatistics();
      _notifyIfAlive();
    } catch (e) {
      debugPrint('Library visibility refresh failed: $e');
    }
  }

  bool _sameSet(Set<String>? a, Set<String>? b) {
    if (a == null || b == null) return a == null && b == null;
    return a.length == b.length && a.containsAll(b);
  }

  Future<void> _initializeLibraryAsync() async { try { await _loadPreferences(); await loadAllSongs(); await loadFavoriteSongs(); await loadStatistics(); _isInitialized = true; _notifyIfAlive(); await _autoScanOnStartup(); } catch (e) { debugPrint('LibraryProvider initialization error: $e'); _isInitialized = true; _notifyIfAlive(); } }
  Future<void> _autoScanOnStartup() async { try { final granted = await AudioFileService.requestAudioPermission(); if (_disposed || !granted || !_autoScanEnabled) return; await scanDeviceAudio(); } catch (e) { debugPrint('Startup audio scan failed: $e'); } }
  Future<void> scanDeviceAudio() async {
    if (_disposed || _isScanning) return;
    _isScanning = true;
    _scanError = null;
    final scanProgress = LibraryScanProgressCounter();
    var completed = false;
    _notifyIfAlive();
    await TaskNotificationService.update(
      taskId: 'library_scan',
      title: 'Resonate library scan',
      detail: 'Discovering audio files and updating your library.',
      status: 'running',
      ongoing: true,
    );
    try {
      final folders = await AudioFileService.getSelectedFolders();
      final folderUris = folders.map((folder) => folder['uri']!).toList();
      final restricted = folderUris.isNotEmpty;
      final fingerprint = jsonEncode({
        'folders': folderUris,
        'minimumDurationMs': _minimumScanDurationMs,
        'includeNonMusic': false,
      });
      var afterId = await _db.prepareLibraryScan(fingerprint);
      // Include IDs committed before a previous process interruption.
      scanProgress.addSongIds(
        await _db.getLibraryScanDiscoveredSongIds(fingerprint),
      );
      var hasMore = true;
      while (hasMore && !_disposed) {
        final page = await AudioFileService.scanAudioPage(
          folderUris: folderUris,
          minimumDurationMs: _minimumScanDurationMs,
          afterId: afterId,
          pageSize: 200,
        );
        final songs = page['songs'] as List<Song>;
        scanProgress.addSongs(songs);
        final nextAfterId = page['nextAfterId'] as int;
        hasMore = page['hasMore'] as bool;
        // Songs, discovered IDs and the native MediaStore cursor checkpoint are
        // committed atomically. If the process dies before this transaction,
        // the same page is fetched again; duplicate song IDs are ignored.
        await _db.commitLibraryScanBatch(
          fingerprint: fingerprint,
          lastMediaId: nextAfterId,
          songs: songs,
        );
        afterId = nextAfterId;
        await TaskNotificationService.update(
          taskId: 'library_scan',
          title: 'Resonate library scan',
          detail: 'Found ${scanProgress.uniqueCount} unique tracks so far.',
          status: 'running',
          ongoing: true,
        );
        if (!hasMore) break;
      }
      if (_disposed) return;
      // MediaStore.Audio can omit unusual formats and files that have not
      // been indexed. For explicitly selected SAF folders, run a second pass
      // through the tree scanner. Indexed files resolve back to their canonical
      // MediaStore URI; unindexed audio candidates retain their SAF URI.
      if (restricted) {
        for (final folderUri in folderUris) {
          if (_disposed) return;
          final folderSongs = await AudioFileService.scanModeFolder(folderUri);
          final eligible = folderSongs.where((song) =>
            song.duration.inMilliseconds == 0 ||
            song.duration.inMilliseconds >= _minimumScanDurationMs
          ).toList(growable: false);
          for (var offset = 0; offset < eligible.length; offset += 200) {
            final end = (offset + 200).clamp(0, eligible.length).toInt();
            final batch = eligible.sublist(offset, end);
            await _db.commitLibraryScanBatch(
              fingerprint: fingerprint,
              lastMediaId: afterId,
              songs: batch,
            );
            scanProgress.addSongs(batch);
            await TaskNotificationService.update(
              taskId: 'library_scan',
              title: 'Resonate library scan',
              detail: 'Found ${scanProgress.uniqueCount} unique tracks, including selected-folder audio.',
              status: 'running',
              ongoing: true,
            );
          }
        }
      }
      final discoveredIds = await _db.getLibraryScanDiscoveredSongIds(fingerprint);
      await _visibility.setRestrictedSongIds(
        restricted ? discoveredIds : null,
      );
      await _db.clearLibraryScanCheckpoint(fingerprint);
      _restrictedSongIds = restricted ? discoveredIds : null;
      await loadAllSongs();
      await loadFavoriteSongs();
      await loadStatistics();
      completed = true;
    } catch (e) {
      // Keep the durable checkpoint and old visibility filter. The next scan
      // resumes after the last fully committed page instead of starting over.
      _scanError = e.toString();
      debugPrint('LibraryProvider device scan failed: $e');
    } finally {
      _isScanning = false;
      await TaskNotificationService.update(
        taskId: 'library_scan',
        title: 'Resonate library scan',
        detail: _scanError != null
            ? 'Scan failed: ${_scanError!}'
            : completed
                ? 'Library scan completed. ${scanProgress.uniqueCount} unique tracks found.'
                : 'Library scan stopped before completion. Its checkpoint is saved for the next scan.',
        status: _scanError != null
            ? 'failed'
            : completed
                ? 'completed'
                : 'cancelled',
        ongoing: false,
      );
      _notifyIfAlive();
    }
  }

  /// Rebuilds all database-backed library projections after a recovery restore.
  /// This deliberately does not rescan media or request permissions: the restore
  /// replaces the library database, and the existing folder grants remain local.
  Future<void> reloadAfterBackupRestore() async {
    await _loadPreferences();
    await loadAllSongs();
    await loadFavoriteSongs();
    await loadStatistics();
    _isInitialized = true;
    _notifyIfAlive();
  }

  Future<void> loadAllSongs() async { try { await _visibility.load(); final songs = await _db.getAllSongs(); _allSongs = _visibility.filter(songs, (song) => song.id); _applyFiltersAndSort(); _notifyIfAlive(); } catch (e) { debugPrint('Error loading all songs: $e'); } }
  Future<void> loadFavoriteSongs() async { try { await _visibility.load(); final favorites = await _db.getFavoriteSongs(); _favoriteSongs = _visibility.filter(favorites, (song) => song.id); _applyFiltersAndSort(); _notifyIfAlive(); } catch (e) { debugPrint('Error loading favorite songs: $e'); } }
  Future<void> loadStatistics() async { try { final raw = await _db.getStatistics(); _statistics = Map<String, dynamic>.from(raw); _statistics['totalSongs'] = _allSongs.length; _statistics['favoriteCount'] = _favoriteSongs.length; _notifyIfAlive(); } catch (e) { debugPrint('Error loading statistics: $e'); } }
  Future<void> addSongs(List<Song> songs) async { try { await _db.insertSongs(songs); await loadAllSongs(); await loadStatistics(); } catch (e) { debugPrint('Error adding songs: $e'); } }
  Future<void> searchSongs(String query) async { _searchQuery = query; try { await _visibility.load(); if (query.isEmpty) await loadAllSongs(); else { _filteredSongs = _visibility.filter(await _db.searchSongs(query), (song) => song.id); _applySorting(); } _notifyIfAlive(); } catch (e) { debugPrint('Error searching songs: $e'); } }
  Future<void> setSortBy(String sortBy) async { _sortBy = sortBy; await _saveSortPreference(); _applySorting(); _notifyIfAlive(); }
  Future<void> setFilterBy(String filterBy) async { _filterBy = filterBy; await _saveFilterPreference(); _applyFiltersAndSort(); _notifyIfAlive(); }
  Future<List<Song>> getSongsByArtist(String artist) async { await _visibility.load(); return _visibility.filter(await _db.getSongsByArtist(artist), (song) => song.id); }
  Future<List<Song>> getSongsByAlbum(String album) async { await _visibility.load(); return _visibility.filter(await _db.getSongsByAlbum(album), (song) => song.id); }
  Future<void> addFavorite(Song song) async { try { await _db.addFavorite(song.id); await loadFavoriteSongs(); await loadStatistics(); } catch (e) { debugPrint('Error adding favorite: $e'); } }
  Future<void> removeFavorite(String songId) async { try { await _db.removeFavorite(songId); await loadFavoriteSongs(); await loadStatistics(); } catch (e) { debugPrint('Error removing favorite: $e'); } }
  Future<void> toggleFavorite(Song song) async { if (isFavoriteSync(song.id)) { await removeFavorite(song.id); } else { await addFavorite(song); } }
  Future<bool> isFavorite(String songId) async => _db.isFavorite(songId);
  Future<void> updatePlayCount(String songId) async { try { await _db.updateSongPlayCount(songId); await loadStatistics(); } catch (e) { debugPrint('Error updating song play count: $e'); } }
  Future<void> deleteSong(String songId) async { try { await _db.deleteSong(songId); await loadAllSongs(); await loadFavoriteSongs(); await loadStatistics(); } catch (e) { debugPrint('Error deleting song: $e'); } }
  void _applyFiltersAndSort() { _filteredSongs = List.from(_allSongs); if (_filterBy == 'favorites') _filteredSongs = _filteredSongs.where((song) => isFavoriteSync(song.id)).toList(); if (_filterBy == 'recent') _filteredSongs.sort((a, b) => b.dateAdded.compareTo(a.dateAdded)); if (_searchQuery.isNotEmpty) { final query = _searchQuery.toLowerCase(); _filteredSongs = _filteredSongs.where((song) => song.title.toLowerCase().contains(query) || song.artist.toLowerCase().contains(query) || song.album.toLowerCase().contains(query)).toList(); } _applySorting(); }
  void _applySorting() { switch (_sortBy) { case 'title': _filteredSongs.sort((a,b)=>a.title.toLowerCase().compareTo(b.title.toLowerCase())); break; case 'artist': _filteredSongs.sort((a,b)=>a.artist.toLowerCase().compareTo(b.artist.toLowerCase())); break; case 'album': _filteredSongs.sort((a,b)=>a.album.toLowerCase().compareTo(b.album.toLowerCase())); break; case 'date_added': _filteredSongs.sort((a,b)=>b.dateAdded.compareTo(a.dateAdded)); break; case 'duration': _filteredSongs.sort((a,b)=>b.duration.compareTo(a.duration)); break; } }
  Future<void> _saveSortPreference() async { final prefs = await SharedPreferences.getInstance(); await prefs.setString('library_sort_by', _sortBy); BackupChangeTracker.changed(); }
  Future<void> _saveFilterPreference() async { final prefs = await SharedPreferences.getInstance(); await prefs.setString('library_filter_by', _filterBy); BackupChangeTracker.changed(); }
  Future<void> setAutoScanEnabled(bool enabled) async { _autoScanEnabled = enabled; final prefs = await SharedPreferences.getInstance(); await prefs.setBool('library_auto_scan', enabled); BackupChangeTracker.changed(); _notifyIfAlive(); }
  Future<void> setMinimumScanDuration(int milliseconds) async { _minimumScanDurationMs = milliseconds.clamp(0, 3600000).toInt(); final prefs = await SharedPreferences.getInstance(); await prefs.setInt('library_min_duration_ms', _minimumScanDurationMs); BackupChangeTracker.changed(); _notifyIfAlive(); }
  Future<void> _loadPreferences() async { await _visibility.load(); final prefs = await SharedPreferences.getInstance(); _sortBy = prefs.getString('library_sort_by') ?? 'title'; _filterBy = prefs.getString('library_filter_by') ?? 'all'; _autoScanEnabled = prefs.getBool('library_auto_scan') ?? true; _minimumScanDurationMs = prefs.getInt('library_min_duration_ms') ?? 30000; _restrictedSongIds = _visibility.restrictedSongIds; }

  @override
  void dispose() {
    _disposed = true;
    _visibility.removeListener(_onVisibilityChanged);
    DatabaseHelper.restoreGeneration.removeListener(_onDatabaseRestored);
    super.dispose();
  }
}
