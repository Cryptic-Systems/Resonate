import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/dj_analysis.dart';
import '../models/dj_analysis_readiness.dart';
import '../models/song.dart';
import 'database_helper.dart';
import 'psychic_track_analysis_bridge.dart';
import 'dj_bpm_estimator.dart';
import '../dj_engine/analysis/dj_pcm_profile_analyzer.dart';
import '../dj_engine/analysis/dj_profile_serializer.dart';
import '../dj_engine/core/dj_types.dart';

/// Loads and computes BPM / key hints for library tracks (DJ Mode).
///
/// Analysis is cached permanently in SQLite with [DjAnalysis.analysisVersion].
/// Playback never blocks on analysis; missing or stale rows degrade gracefully.
class DjAnalysisService {
  DjAnalysisService({DatabaseHelper? database, DjBpmEstimator? estimator})
      : _db = database ?? DatabaseHelper(),
        _estimator = estimator ?? DjBpmEstimator();

  final DatabaseHelper _db;
  final DjBpmEstimator _estimator;
  final DjProfileSerializer _profileSerializer = const DjProfileSerializer();
  final Map<String, DjTrackProfile> _profileMemory = {};
  final Map<String, DjAnalysis> _memory = {};
  final Set<String> _inFlight = {};
  final Map<String, Completer<void>> _inFlightDone = {};
  int _analysisGeneration = 0;

  /// Best-effort cancellation for native PCM decode currently used by DJ analysis.
  /// The generation also prevents this song from starting more windows or
  /// persisting a profile after the user has requested a stop. 
  void cancelCurrentAnalysis() {
    _analysisGeneration++;
    // ignore: unawaited_futures
    _estimator.cancelNativePcmAnalysis();
  }

  Future<DjAnalysis?> getAnalysis(String songId) async {
    final cached = _memory[songId];
    if (cached != null) return cached;
    try {
      final row = await _db.getDjAnalysis(songId);
      if (row != null) {
        _memory[songId] = row;
        return row;
      }
    } catch (e) {
      debugPrint('DjAnalysisService.getAnalysis: $e');
    }
    return null;
  }

  /// Returns a persisted V2 profile only when it is still compatible with
  /// the current analysis pipeline and the cached song identity.
  ///
  /// A stale profile is treated as missing rather than being allowed to drive
  /// an advanced transition. Playback can then use legacy analysis/fallback.
  Future<DjTrackProfile?> getProfile(String songId) async {
    final cached = _profileMemory[songId];
    if (cached != null && _profileIsValid(cached, await getAnalysis(songId))) {
      return cached;
    }
    _profileMemory.remove(songId);

    try {
      final raw = await _db.getDjProfileJson(songId);
      if (raw == null || raw.isEmpty) return null;
      final profile = _profileSerializer.decode(raw);
      final analysis = await getAnalysis(songId);
      if (!_profileIsValid(profile, analysis)) {
        await _db.deleteDjProfile(songId);
        return null;
      }
      _profileMemory[songId] = profile;
      return profile;
    } catch (e) {
      debugPrint('DjAnalysisService.getProfile: $e');
      return null;
    }
  }

  /// Psychic's advisory whole-track report persisted alongside the DJ profile.
  /// Null means the profile predates Psychic integration or the scan lacked data.
  Future<Map<String, dynamic>?> getPsychicAnalysis(String songId) async {
    final profile = await getProfile(songId);
    final report = profile?.psychicAnalysis;
    return report == null ? null : Map<String, dynamic>.from(report);
  }

  /// Remove only the Psychic report while retaining the DJ profile. A forced
  /// refresh must fail closed rather than reusing an older report if the new
  /// PCM scan cannot produce a replacement.
  Future<void> clearPsychicAnalysis(String songId) async {
    final profile = await getProfile(songId);
    if (profile == null || profile.psychicAnalysis == null) return;
    final cleared = profile.copyWith(clearPsychicAnalysis: true);
    await saveProfile(cleared);
  }

  /// Feature-by-feature assessment; sampled PCM windows are not full-track coverage.
  Future<DjAnalysisReadiness> getReadiness(String songId) async {
    final analysis = await getAnalysis(songId);
    final profile = await getProfile(songId);
    final report = profile?.psychicAnalysis;
    final hasReport = !Platform.isAndroid || report != null;
    final sampled = report?['sampledDurationSeconds'];
    final psychicUsable = !Platform.isAndroid ||
        (report?['sufficientData'] == true && sampled is num &&
            sampled.isFinite && sampled >= 8.0);
    return DjAnalysisReadiness.evaluate(
      analysis: analysis,
      profile: profile,
      hasPsychicReport: hasReport,
      hasUsablePsychicAnalysis: psychicUsable,
    );
  }

  /// Valid measured waveform samples; this is not full-track completion.
  Future<bool> hasWaveformProfile(String songId) async =>
      (await getReadiness(songId)).hasWaveformEvidence;

  /// True when this profile has a persisted Psychic attempt, including a
  /// report that explicitly records insufficient sampled coverage.
  Future<bool> hasPsychicReport(String songId) async {
    if (!Platform.isAndroid) return true;
    return await getPsychicAnalysis(songId) != null;
  }

  /// True only when Psychic has a usable, persisted report for this track.
  Future<bool> hasPsychicAnalysis(String songId) async {
    if (!await hasPsychicReport(songId)) return false;
    final report = await getPsychicAnalysis(songId);
    if (report == null || report['sufficientData'] != true) return false;
    final sampled = report['sampledDurationSeconds'];
    return sampled is num && sampled.isFinite && sampled >= 8.0;
  }

  bool _profileIsValid(DjTrackProfile profile, DjAnalysis? analysis) {
    if (profile.analysisVersion < DjAnalysis.currentVersion) return false;
    if (analysis != null) {
      if (analysis.analysisVersion < DjAnalysis.currentVersion) return false;
      final profileDuration = profile.durationMs;
      final analysisDuration = analysis.durationMs;
      if (profileDuration != null &&
          analysisDuration != null &&
          profileDuration > 0 &&
          analysisDuration > 0 &&
          (profileDuration - analysisDuration).abs() > 1500) {
        return false;
      }
    }
    return true;
  }

  Future<void> saveProfile(
    DjTrackProfile profile, {
    bool Function()? shouldCommit,
  }) async {
    if (shouldCommit != null && !shouldCommit()) return;
    try {
      await _db.upsertDjProfileJson(
        songId: profile.songId,
        fingerprint: profile.fingerprint,
        durationMs: profile.durationMs,
        analyzedAt: DateTime.now(),
        analysisVersion: profile.analysisVersion,
        profileJson: _profileSerializer.encode(profile),
        shouldCommit: shouldCommit,
      );
      if (shouldCommit != null && !shouldCommit()) return;
      _profileMemory[profile.songId] = profile;
    } catch (e) {
      debugPrint('DjAnalysisService.saveProfile: $e');
    }
  }

  Future<void> saveAnalysis(
    DjAnalysis analysis, {
    bool Function()? shouldCommit,
  }) async {
    if (shouldCommit != null && !shouldCommit()) return;
    try {
      await _db.upsertDjAnalysis(analysis, shouldCommit: shouldCommit);
      if (shouldCommit != null && !shouldCommit()) return;
      _memory[analysis.songId] = analysis;
    } catch (e) {
      debugPrint('DjAnalysisService.saveAnalysis: $e');
    }
  }

  /// Whether cached analysis is still valid for this song file.
  bool _identityMatches(DjAnalysis existing, Song song, int? sizeBytes) {
    if (existing.durationMs != null &&
        song.duration.inMilliseconds > 0 &&
        (existing.durationMs! - song.duration.inMilliseconds).abs() > 1500) {
      return false;
    }
    if (sizeBytes != null &&
        existing.fileSizeBytes != null &&
        existing.fileSizeBytes != sizeBytes) {
      return false;
    }
    return true;
  }

  Future<int?> _fileSize(String path) async {
    try {
      if (path.startsWith('content://') || path.startsWith('file://')) {
        return null; // size optional for content URIs
      }
      final f = File(path);
      if (await f.exists()) return await f.length();
    } catch (_) {}
    return null;
  }

  /// Ensure we have a cached row. Safe to call from preload / idle (async).
  ///
  /// Re-analyzes when [force] is true, version is stale, or file identity changed.
  Future<DjAnalysis> analyzeSong(
    Song song, {
    bool force = false,
    bool Function()? shouldContinue,
  }) async {
    final generation = _analysisGeneration;
    bool cancelled() =>
        generation != _analysisGeneration || !(shouldContinue?.call() ?? true);
    if (!force) {
      final existing = await getAnalysis(song.id);
      if (existing != null) {
        final size = await _fileSize(song.filePath);
        final identityOk = _identityMatches(existing, song, size);
        final usable = existing.hasUsableBpm ||
            existing.hasUsableKey ||
            existing.bpmConfidence > 0;
        if (!existing.isStale && identityOk && usable) {
          return existing;
        }
        // Stale version or identity mismatch → fall through to re-analyze.
        // Empty prior attempt with current version: skip re-work unless forced.
        if (!existing.isStale &&
            identityOk &&
            existing.analyzedAt != null &&
            !usable) {
          return existing;
        }
      }
    }

    if (_inFlight.contains(song.id)) {
      if (force) {
        // A forced Psychic refresh must not fall through to a previous
        // persisted report merely because DJ/background analysis is already
        // running for this song. Wait for that scan, then perform this
        // explicitly requested fresh pass.
        await _inFlightDone[song.id]?.future;
        return analyzeSong(song, force: true, shouldContinue: shouldContinue);
      }
      final existing = await getAnalysis(song.id);
      return existing ??
          DjAnalysis(
            songId: song.id,
            bpmConfidence: 0.0,
            analysisVersion: DjAnalysis.currentVersion,
          );
    }
    // Reserve this song before the first await. Otherwise a background
    // preload can enter while stale-report invalidation is reading/writing
    // the profile, producing two concurrent scans for the same track.
    _inFlight.add(song.id);
    final completion = Completer<void>();
    _inFlightDone[song.id] = completion;
    try {
      if (force) await clearPsychicAnalysis(song.id);
      if (cancelled()) {
        return DjAnalysis(
          songId: song.id,
          bpmConfidence: 0.0,
          analysisVersion: DjAnalysis.currentVersion,
        );
      }
      final size = await _fileSize(song.filePath);
      var estimate = await _estimateWithV2Profile(song, null, isCancelled: cancelled);
      if (estimate == null && !cancelled()) {
        estimate = await _estimator.estimateFile(
          song.filePath,
          durationMs: song.duration.inMilliseconds,
          isCancelled: cancelled,
        );
      }
      if (cancelled()) {
        return DjAnalysis(
          songId: song.id,
          bpmConfidence: 0.0,
          analysisVersion: DjAnalysis.currentVersion,
        );
      }
      if (cancelled()) {
        return DjAnalysis(
          songId: song.id,
          bpmConfidence: 0.0,
          analysisVersion: DjAnalysis.currentVersion,
        );
      }
      final analysis = estimate == null
          ? DjAnalysis(
              songId: song.id,
              bpmConfidence: 0.0,
              analyzedAt: DateTime.now(),
              analysisVersion: DjAnalysis.currentVersion,
              bpmSource: 'none',
              fileSizeBytes: size,
              durationMs: song.duration.inMilliseconds > 0
                  ? song.duration.inMilliseconds
                  : null,
            )
          : DjAnalysis(
              songId: song.id,
              bpm: (estimate.bpm > 40 && estimate.bpm < 240)
                  ? estimate.bpm
                  : null,
              bpmConfidence: estimate.confidence,
              beatOffsetMs: estimate.beatOffsetMs,
              keyRoot: estimate.keyRoot,
              keyMode: estimate.keyMode,
              keyConfidence: estimate.keyConfidence,
              analyzedAt: DateTime.now(),
              analysisVersion: DjAnalysis.currentVersion,
              bpmSource: estimate.source,
              fileSizeBytes: size,
              durationMs: song.duration.inMilliseconds > 0
                  ? song.duration.inMilliseconds
                  : null,
              energy: estimate.energy,
              loudness: estimate.loudness,
              introHintMs: estimate.introHintMs,
              outroHintMs: estimate.outroHintMs,
              sectionHint: estimate.sectionHint,
            );
      await saveAnalysis(analysis, shouldCommit: () => !cancelled());
      return analysis;
    } catch (e) {
      debugPrint('DjAnalysisService.analyzeSong: $e');
      return DjAnalysis(
        songId: song.id,
        bpmConfidence: 0.0,
        analyzedAt: DateTime.now(),
        analysisVersion: DjAnalysis.currentVersion,
        bpmSource: 'error',
      );
    } finally {
      _inFlight.remove(song.id);
      if (identical(_inFlightDone[song.id], completion)) {
        _inFlightDone.remove(song.id);
      }
      if (!completion.isCompleted) completion.complete();
    }
  }

  @visibleForTesting
  static List<int> analysisWindowStartPositions(
    int durationMs, {
    double sampleSeconds = 8.0,
  }) {
    if (durationMs <= 0) return const <int>[];
    final windowMs = (sampleSeconds * 1000).round().clamp(4000, 25000).toInt();
    final positions = <int>{0};
    if (durationMs > windowMs * 2) {
      positions
        ..add((durationMs * 0.33).round().clamp(0, durationMs - windowMs).toInt())
        ..add((durationMs * 0.66).round().clamp(0, durationMs - windowMs).toInt());
    }
    if (durationMs > windowMs) {
      positions.add((durationMs - windowMs).clamp(0, durationMs - 1).toInt());
    }
    return positions.toList()..sort();
  }

  Future<DjBpmEstimate?> _estimateWithV2Profile(
    Song song,
    DjBpmEstimate? legacy, {
    bool Function()? isCancelled,
  }) async {
    final durationMs = song.duration.inMilliseconds;
    if (durationMs <= 0) return legacy;

    final windows = <DjDecodedPcmWindow>[];
    double? maxSafeBassDb;
    Future<void> addWindow(int startMs, String role, double seconds) async {
      if (isCancelled?.call() ?? false) return;
      final decoded = await _estimator.extractDecodedPcmWindow(
        song.filePath,
        maxSeconds: seconds,
        startMs: startMs,
      );
      if (decoded == null) return;
      final probedSafeBass = await _estimator.probeMaxBassGainDb(
        decoded.pcm,
        sampleRate: decoded.sampleRate,
        channels: decoded.channels,
        shelfFreqHz: 80,
        ceilingDb: -0.1,
        marginDb: 1,
      );
      if (probedSafeBass != null) {
        maxSafeBassDb = maxSafeBassDb == null
            ? probedSafeBass
            : (maxSafeBassDb! < probedSafeBass ? maxSafeBassDb : probedSafeBass);
      }
      windows.add(
        DjDecodedPcmWindow(
          pcm: decoded.pcm,
          sampleRate: decoded.sampleRate,
          channels: decoded.channels,
          startMs: decoded.startMs,
          role: role,
        ),
      );
    }

    // Four short, distributed windows retain intro/middle/outro structure.
    // This replaces six V2 windows plus two legacy PCM decodes per song.
    const sampleSeconds = 8.0;
    final windowMs = (sampleSeconds * 1000).round();
    final ordered = analysisWindowStartPositions(durationMs, sampleSeconds: sampleSeconds);
    for (final startMs in ordered) {
      if (isCancelled?.call() ?? false) return null;
      final role = startMs == 0
          ? 'start'
          : (startMs >= durationMs - windowMs - 1000 ? 'end' : 'mid');
      await addWindow(startMs, role, sampleSeconds);
      if (isCancelled?.call() ?? false) return null;
      // Yield between bounded decoder windows so UI and playback work can
      // retain scheduling priority on lower-powered devices.
      await Future<void>.delayed(const Duration(milliseconds: 90));
    }

    if (windows.isEmpty) {
      if (legacy == null || legacy.outroHintMs == null) return legacy;
      return DjBpmEstimate(
        bpm: legacy.bpm,
        confidence: legacy.confidence,
        beatOffsetMs: legacy.beatOffsetMs,
        source: legacy.source,
        keyRoot: legacy.keyRoot,
        keyMode: legacy.keyMode,
        keyConfidence: legacy.keyConfidence,
        energy: legacy.energy,
        loudness: legacy.loudness,
        introHintMs: legacy.introHintMs,
        outroHintMs: (durationMs - legacy.outroHintMs!)
            .clamp(0, durationMs)
            .toInt(),
        sectionHint: legacy.sectionHint,
      );
    }

    if (isCancelled?.call() ?? false) return null;
    // PCM profiling is CPU-bound. Run it on a worker isolate so the UI
    // isolate remains responsive while library analysis is in progress.
    final profile = await compute(
      _analyzeDjProfileInBackground,
      <String, dynamic>{
        'songId': song.id,
        'durationMs': durationMs,
        'windows': windows,
        'maxSafeBassDb': maxSafeBassDb,
        'analysisVersion': DjAnalysis.currentVersion,
      },
      debugLabel: 'dj_pcm_profile_analysis',
    );
    if (isCancelled?.call() ?? false) return null;
    final psychicAnalysis =
        await PsychicTrackAnalysisBridge.analyze(song, windows);
    if (isCancelled?.call() ?? false) return null;
    final enrichedProfile = psychicAnalysis == null
        ? profile
        : profile.copyWith(psychicAnalysis: psychicAnalysis);
    await saveProfile(enrichedProfile, shouldCommit: () => !(isCancelled?.call() ?? false));

    final bpm = profile.beatGrid.bpm ?? legacy?.bpm ?? 0;
    final bpmConfidence = profile.hasTempo
        ? profile.beatGrid!.confidence
        : legacy?.confidence ?? 0;
    final keyRoot = profile.hasKey ? profile.keyRoot : legacy?.keyRoot;
    final keyMode = profile.hasKey ? profile.keyMode : legacy?.keyMode;
    final keyConfidence = profile.hasKey
        ? profile.keyConfidence
        : legacy?.keyConfidence ?? 0;
    final beatOffset = profile.beatGrid.firstBeatMs ?? legacy?.beatOffsetMs ?? 0;

    return DjBpmEstimate(
      bpm: bpm,
      confidence: bpmConfidence,
      beatOffsetMs: beatOffset,
      source: profile.hasTempo ? 'pcm_profile_v2' : legacy?.source ?? 'none',
      keyRoot: keyRoot,
      keyMode: keyMode,
      keyConfidence: keyConfidence,
      energy: profile.energyCurve.isNotEmpty
          ? profile.energyCurve.fold<double>(
                0.0,
                (sum, point) => sum + point.value,
              ) /
              profile.energyCurve.length
          : legacy?.energy,
      loudness: profile.energyCurve.isNotEmpty
          ? profile.energyCurve.fold<double>(
                0.0,
                (sum, point) => sum + point.loudness,
              ) /
              profile.energyCurve.length
          : legacy?.loudness,
      introHintMs: profile.transitions.bestIntroMs ?? legacy?.introHintMs,
      outroHintMs: profile.transitions.bestOutroMs ??
          (legacy?.outroHintMs == null
              ? null
              : (durationMs - legacy!.outroHintMs!)
                  .clamp(0, durationMs)
                  .toInt()),
      sectionHint: profile.sections.isNotEmpty
          ? (profile.sections
                .toList()
                ..sort((a, b) => b.confidence.compareTo(a.confidence)))
              .first
              .type
              .name
          : legacy?.sectionHint,
    );
  }

  /// Fire-and-forget analysis for preload / idle.

  /// Prefer cache; only recompute when missing/stale. Safe for handoff path.
  Future<DjAnalysis> analyzeSongCachedFirst(Song song) async {
    final existing = await getAnalysis(song.id);
    if (existing != null &&
        !existing.isStale &&
        (existing.hasUsableBpm ||
            existing.hasUsableKey ||
            existing.hasUsableEnergy)) {
      return existing;
    }
    return analyzeSong(song);
  }
  void scheduleAnalyze(Song song) {
    final cached = _memory[song.id];
    if (_inFlight.contains(song.id)) return;
    if (cached != null &&
        !cached.isStale &&
        (cached.hasUsableBpm || cached.hasUsableKey)) {
      return;
    }
    // ignore: unawaited_futures
    analyzeSong(song);
  }

  void forget(String songId) {
    _memory.remove(songId);
    _profileMemory.remove(songId);
  }

  void clearMemory() {
    _memory.clear();
    _profileMemory.clear();
  }
}


/// Isolate entry point for CPU-heavy PCM profiling. Keep this top-level so
/// Flutter can execute it away from the UI isolate.
DjTrackProfile _analyzeDjProfileInBackground(Map<String, dynamic> args) {
  return const DjPcmProfileAnalyzer().analyze(
    songId: args['songId'] as String,
    durationMs: args['durationMs'] as int,
    windows: (args['windows'] as List).cast<DjDecodedPcmWindow>(),
    maxSafeBassDb: args['maxSafeBassDb'] as double?,
    analysisVersion: args['analysisVersion'] as int,
  );
}
