import 'dart:async';
import 'package:flutter/foundation.dart';
import '../providers/intelligence_provider.dart';
import '../providers/music_provider.dart';
import '../services/companion_decision_log.dart';
import '../services/intelligence_settings_store.dart';
import '../services/local_intent_parser.dart';
import 'voice_cue_service.dart';
import 'voice_cue_router.dart';

class CompanionCommandResult {
  final bool ok;
  final String message;
  const CompanionCommandResult({required this.ok, required this.message});
}

/// Runs structured companion intents against existing local providers only.
class CompanionCommandExecutor {
  final MusicProvider music;
  final IntelligenceProvider intelligence;
  CompanionCommandExecutor({
    required this.music,
    required this.intelligence,
  });

  Future<CompanionCommandResult> execute(CompanionIntent intent) async {
    final result = await _execute(intent);
    if (result.ok) {
      final origin = music.isDjDualDeckSessionActive
          ? VoiceCueOrigin.djManual
          : VoiceCueOrigin.playerAuto;
      unawaited(VoiceCueService.instance.speak(
        cueId: 'ask_resonate_companion.voice_ask_got_it',
        origin: origin,
        eventId: 'ask_resonate_${intent.action.name}_${DateTime.now().microsecondsSinceEpoch}',
        confirmed: true,
      ));
    }
    await CompanionDecisionLog.record(
      source: 'ask_resonate',
      action: intent.action.name,
      detail: result.message,
      songId: music.currentSong?.id,
    );
    return result;
  }

  Future<CompanionCommandResult> _execute(CompanionIntent intent) async {
    if (!intelligence.isEnabled &&
        intent.action != CompanionAction.explainSession &&
        intent.action != CompanionAction.excludedRequest) {
      return const CompanionCommandResult(
        ok: false,
        message: 'Intelligence is off. Enable it in Settings to use Ask Resonate actions.',
      );
    }
    try {
      switch (intent.action) {
        case CompanionAction.explainSession:
          return CompanionCommandResult(
            ok: true,
            message: intelligence.sessionSummary.isNotEmpty
                ? intelligence.sessionSummary
                : 'Not enough listening in this session yet for a clear read.',
          );
        case CompanionAction.increaseExploration:
          final cur = await IntelligenceSettingsStore.exploration();
          final next = (cur + 15).clamp(0, 100);
          await IntelligenceSettingsStore.setExploration(next);
          await intelligence.refreshRecommendations();
          return CompanionCommandResult(ok: true,
            message: 'Exploration up to $next%. I will lean toward less-played local picks.');
        case CompanionAction.decreaseExploration:
          final cur = await IntelligenceSettingsStore.exploration();
          final next = (cur - 15).clamp(0, 100);
          await IntelligenceSettingsStore.setExploration(next);
          await intelligence.refreshRecommendations();
          return CompanionCommandResult(ok: true,
            message: 'Exploration down to $next%. I will stick closer to familiar patterns.');
        case CompanionAction.avoidArtist:
          final song = music.currentSong;
          if (song == null) return const CompanionCommandResult(ok: false,
            message: 'Nothing is playing — open a track first, then avoid that artist.');
          await intelligence.rateRecommendation(song.id, false);
          await intelligence.avoidArtist(song.artist);
          return CompanionCommandResult(ok: true,
            message: 'I will downrank ${song.artist} for a while based on this session.');
        case CompanionAction.similarToCurrent:
          final current = music.currentSong;
          final sourceSongId = current?.id;
          if (intelligence.recommendations.isEmpty) await intelligence.refreshRecommendations();
          if (sourceSongId != music.currentSong?.id) {
            return const CompanionCommandResult(
              ok: false,
              message: 'Playback changed while I was preparing similar tracks. Please try the command again.',
            );
          }
          final list = intelligence.recommendations.map((r) => r.song).toList();
          if (list.isEmpty) return const CompanionCommandResult(ok: false,
            message: 'No similar picks yet — play a bit more so local patterns can form.');
          final preferred = current == null ? list : [
            ...list.where((s) => s.artist == current.artist),
            ...list.where((s) => s.artist != current.artist),
          ];
          await music.playSong(
            preferred.first,
            queue: preferred,
            startIndex: 0,
            preserveQueueOrder: true,
          );
          return CompanionCommandResult(ok: true,
            message: current == null
                ? 'Started a queue from your top local recommendations.'
                : 'Playing tracks similar to "${current.title}" using local recommendations.');
        case CompanionAction.excludedRequest:
          return const CompanionCommandResult(
            ok: false,
            message: 'Companion cannot create, evolve, edit, rebuild, or export mixes or user data. I can explain existing Resonate features and help with supported playback actions.',
          );
        case CompanionAction.playTopRecommendation:
          final recs = intelligence.recommendations;
          if (recs.isEmpty) return const CompanionCommandResult(ok: false,
            message: 'No recommendations ready yet.');
          final songs = recs.map((r) => r.song).toList();
          await music.playSong(
            songs.first,
            queue: songs,
            startIndex: 0,
            preserveQueueOrder: true,
          );
          return CompanionCommandResult(ok: true,
            message: 'Playing "${songs.first.title}" — ${recs.first.reason}');
        case CompanionAction.unknown:
          return const CompanionCommandResult(ok: false,
            message: 'Try a supported request — e.g. play similar tracks, avoid this artist, or explain this session.');
      }
    } catch (e) {
      debugPrint('Companion command failed: $e');
      return CompanionCommandResult(ok: false, message: 'Something went wrong: $e');
    }
  }
}
