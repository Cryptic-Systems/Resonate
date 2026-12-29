import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_knowledge_catalog.dart';

void main() {
  group('CompanionKnowledgeCatalog', () {
    test('knowledge entries have unique stable IDs', () {
      final ids = CompanionKnowledgeCatalog.entries.map((entry) => entry.id);
      expect(ids.toSet().length, ids.length);
    });

    test('finds library and playlist knowledge without granting execution', () {
      final results = CompanionKnowledgeCatalog.search('show my playlists');
      expect(results, isNotEmpty);
      expect(results.first.id, 'library.playlists');
      expect(
        results.first.availability,
        CompanionKnowledgeAvailability.limited,
      );
      expect(
        results.first.limitations,
        contains('does not yet expose typed playlist actions'),
      );
    });

    test('covers verified playback automation and device settings without execution', () {
      final focus = CompanionKnowledgeCatalog.byId('playback.audio_focus');
      final bluetooth = CompanionKnowledgeCatalog.byId('playback.bluetooth_controls');
      final speed = CompanionKnowledgeCatalog.byId('playback.speed_pitch');
      final normalization = CompanionKnowledgeCatalog.byId('playback.normalization');
      expect(focus, isNotNull);
      expect(focus!.limitations, contains('call-specific'));
      expect(bluetooth, isNotNull);
      expect(bluetooth!.availability, CompanionKnowledgeAvailability.limited);
      expect(speed!.sourceEvidence, contains('setSpeed'));
      expect(normalization!.sourceEvidence, contains('setTargetLoudness'));
    });

    test('covers DJ transition preferences and advanced settings boundaries', () {
      final dj = CompanionKnowledgeCatalog.byId('dj.mode_settings');
      final settings = CompanionKnowledgeCatalog.byId('system.device_settings');
      expect(dj, isNotNull);
      expect(dj!.keywords, contains('harmonic mix'));
      expect(dj.limitations, contains('must not change'));
      expect(settings, isNotNull);
      expect(settings!.limitations, contains('must not perform resets'));
    });

    test('finds Psychic analysis and calibration separately', () {
      expect(
        CompanionKnowledgeCatalog.search('Psychic track analysis')
            .map((entry) => entry.id),
        contains('psychic.track_analysis'),
      );
      expect(
        CompanionKnowledgeCatalog.search('microphone acoustic calibration')
            .map((entry) => entry.id),
        contains('psychic.calibration'),
      );
    });

    test('describes all verified listening modes', () {
      final modes = CompanionKnowledgeCatalog.byId('modes.listening_modes');
      expect(modes, isNotNull);
      for (final mode in [
        'Normal',
        'Running',
        'Workout',
        'Driving',
        'Work',
        'Podcast',
        'Motivation',
        'Audiobook',
        'Sleep',
      ]) {
        expect(modes!.summary, contains(mode));
      }
    });

    test('mix and export knowledge is informationally excluded', () {
      final mix = CompanionKnowledgeCatalog.byId('dj.mix_workflows');
      final export = CompanionKnowledgeCatalog.byId('dj.export_center');
      expect(mix!.availability, CompanionKnowledgeAvailability.excludedFromCompanion);
      expect(export!.availability, CompanionKnowledgeAvailability.excludedFromCompanion);
      expect(mix.limitations, contains('must not create'));
      expect(export.limitations, contains('cannot initiate'));
    });

    test('unknown scheduler is never described as an implemented capability', () {
      final alarms = CompanionKnowledgeCatalog.byId('routines.alarms');
      expect(alarms!.availability, CompanionKnowledgeAvailability.informationalOnly);
      expect(alarms.limitations, contains('not been verified'));
    });

    test('search is bounded and handles empty input', () {
      expect(CompanionKnowledgeCatalog.search(''), isEmpty);
      expect(CompanionKnowledgeCatalog.search('   '), isEmpty);
      expect(CompanionKnowledgeCatalog.search('playback', limit: 2), hasLength(2));
      expect(CompanionKnowledgeCatalog.search('playback', limit: 0), isEmpty);
    });
  });
}
