import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/mix_export_manifest.dart';
import 'package:resonate/services/mix_export_render_plan.dart';
import 'package:resonate/services/mix_export_timeline.dart';

Map<String, Object?> _manifest() => {
  'schemaVersion': 1,
  'mixRevision': 2,
  'scope': 'playlist',
  'scopeId': 'playlist-1',
  'createdAtUtc': '2026-12-16T08:00:00.000Z',
  'sampleRate': 44100,
  'channels': 2,
  'bitrateKbps': 320,
  'tracks': [
    {'songId': 'a', 'title': 'A', 'artist': 'Artist A', 'album': 'Album', 'sourceUri': 'content://media/a', 'durationMs': 180000},
    {'songId': 'b', 'title': 'B', 'artist': 'Artist B', 'album': 'Album', 'sourceUri': 'content://media/b', 'durationMs': 190000},
  ],
  'transitions': [
    {
      'outgoingSongId': 'a',
      'incomingSongId': 'b',
      'kind': 'safeCrossfade',
      'outgoingStartMs': 176000,
      'incomingStartMs': 0,
      'durationMs': 4000,
      'confidence': 0.5,
      'fallback': true,
      'fallbackReason': 'insufficient_analysis_confidence',
      'steps': <Object?>[],
    },
  ],
  'dspSettings': {'masterEnabled': true, 'limiterEnabled': true},
};

void main() {
  group('MixExportManifest', () {
    test('round-trips an immutable, versioned mix snapshot', () {
      final encoded = jsonEncode(_manifest());
      final decoded = MixExportManifest.fromJson(encoded);
      final restored = MixExportManifest.fromJson(decoded.toJson());

      expect(restored.schemaVersion, 1);
      expect(restored.mixRevision, 2);
      expect(restored.tracks.map((track) => track.songId), ['a', 'b']);
      expect(restored.transitions.single.fallback, isTrue);
      expect(restored.dspSettings['limiterEnabled'], isTrue);
      expect(() => restored.tracks.add(restored.tracks.first), throwsUnsupportedError);
    });

    test('deep-freezes nested DSP settings restored from JSON', () {
      final decoded = MixExportManifest.fromJson(jsonEncode(_manifest()));
      final nested = decoded.dspSettings['nested'];
      expect(nested, isNull);

      final raw = _manifest()..['dspSettings'] = {
        'masterEnabled': true,
        'eq': {'gains': [0.0, 1.0, 2.0]},
      };
      final restored = MixExportManifest.fromJson(jsonEncode(raw));
      final eq = restored.dspSettings['eq'] as Map;
      final gains = eq['gains'] as List;
      expect(() => eq['gains'] = <double>[], throwsUnsupportedError);
      expect(() => gains.add(3.0), throwsUnsupportedError);
    });

    test('rejects a transition that does not match adjacent track order', () {
      final raw = _manifest();
      final transitions = raw['transitions'] as List;
      final invalidTransition =
          Map<String, Object?>.from(transitions.single as Map)
            ..['outgoingSongId'] = 'b';
      raw['transitions'] = [invalidTransition];

      expect(
        () => MixExportManifest.fromJson(jsonEncode(raw)),
        throwsFormatException,
      );
    });

    test('rejects unsupported sample rates and non-UTC timestamps', () {
      final badRate = _manifest()..['sampleRate'] = 192000;
      expect(() => MixExportManifest.fromJson(jsonEncode(badRate)), throwsFormatException);

      final badDate = _manifest()..['createdAtUtc'] = 'not-a-date';
      expect(() => MixExportManifest.fromJson(jsonEncode(badDate)), throwsFormatException);
    });

    test('requires exactly one transition per adjacent pair', () {
      final raw = _manifest()..['transitions'] = <Object?>[];
      expect(() => MixExportManifest.fromJson(jsonEncode(raw)), throwsFormatException);
    });
  });


    test('preserves multiple catalogue-backed SFX cues in the native render plan', () {
      final raw = _manifest();
      final transition = Map<String, Object?>.from(
        (raw['transitions'] as List).single as Map,
      )
        ..['kind'] = 'phraseBlend'
        ..['fallback'] = false
        ..['fallbackReason'] = ''
        ..['steps'] = [
          {
            'action': 'trigger_sfx',
            'atMs': 2000,
            'parameters': {
              'kind': 'phraseBlend',
              'snapped': true,
              'assetId': 'rewind',
              'assetPath': 'assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav',
              'gain': 0.10,
            },
          },
          {
            'action': 'trigger_sfx',
            'atMs': 3000,
            'parameters': {
              'kind': 'phraseBlend',
              'snapped': true,
              'assetId': 'whooshes-whoosh-medium-medium-f044a68bb4',
              'assetPath': 'assets/sfx/catalog/whooshes/whooshes-whoosh-medium-medium-f044a68bb4.wav',
              'gain': 0.08,
            },
          },
        ];
      raw['transitions'] = [transition];

      final manifest = MixExportManifest.fromJson(jsonEncode(raw));
      final timeline = MixExportTimeline.build(manifest);

      expect(timeline.transitions.single.fallback, isFalse);
      expect(timeline.transitions.single.kind, 'phraseBlend');
      final renderPlan = MixExportRenderPlan.fromTimeline(
        manifest: manifest,
        timeline: timeline,
      ).toMap();
      final nativeTransition = (renderPlan['transitions'] as List).single as Map;
      final cues = nativeTransition['sfxCues'] as List;
      expect(cues, hasLength(2));
      expect((cues[0] as Map)['assetId'], 'rewind');
      expect((cues[0] as Map)['assetPath'],
          'assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav');
      expect((cues[0] as Map)['outputFrame'], (178000 * 44100 / 1000).round());
      expect((cues[0] as Map)['gain'], 0.10);
      expect((cues[1] as Map)['assetId'], 'whooshes-whoosh-medium-medium-f044a68bb4');
      expect((cues[1] as Map)['outputFrame'], (179000 * 44100 / 1000).round());
    });

    test('preserves valid SFX when transition technique falls back', () {
      final raw = _manifest();
      final transition = Map<String, Object?>.from(
        (raw['transitions'] as List).single as Map,
      )..['steps'] = [
          {
            'action': 'trigger_sfx',
            'atMs': 0,
            'parameters': {
              'kind': 'safeCrossfade',
              'snapped': true,
              'assetId': 'rewind',
              'assetPath': 'assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav',
              'gain': 0.10,
            },
          },
        ];
      raw['transitions'] = [transition];

      final manifest = MixExportManifest.fromJson(jsonEncode(raw));
      final timeline = MixExportTimeline.build(manifest);
      expect(timeline.transitions.single.fallback, isTrue);

      final renderPlan = MixExportRenderPlan.fromTimeline(
        manifest: manifest,
        timeline: timeline,
      ).toMap();
      final nativeTransition = (renderPlan['transitions'] as List).single as Map;
      final cues = nativeTransition['sfxCues'] as List;
      expect(cues, hasLength(1));
      expect((cues.single as Map)['outputFrame'],
          timeline.transitions.single.outputStartFrame);
    });

    test('allows a cue exactly at the transition start', () {
      final raw = _manifest();
      final transition = Map<String, Object?>.from(
        (raw['transitions'] as List).single as Map,
      )..['steps'] = [
          {
            'action': 'trigger_sfx',
            'atMs': 0,
            'parameters': {
              'kind': 'safeCrossfade',
              'snapped': true,
              'assetId': 'rewind',
              'assetPath': 'assets/sfx/catalog/reverse-whooshes/reverse-whooshes-reverse-whoosh-medium-strong-334a35c64b.wav',
              'gain': 0.10,
            },
          },
        ];
      raw['transitions'] = [transition];

      final manifest = MixExportManifest.fromJson(jsonEncode(raw));
      final timeline = MixExportTimeline.build(manifest);
      final renderPlan = MixExportRenderPlan.fromTimeline(
        manifest: manifest,
        timeline: timeline,
      ).toMap();
      final cue = (((renderPlan['transitions'] as List).single as Map)['sfxCues'] as List).single as Map;
      expect(cue['outputFrame'], timeline.transitions.single.outputStartFrame);
    });

  group('MixExportTimeline', () {
    test('places adjacent tracks and overlaps on exact sample frames', () {
      final manifest = MixExportManifest.fromJson(jsonEncode(_manifest()));
      final timeline = MixExportTimeline.build(manifest);

      expect(timeline.sampleRate, 44100);
      expect(timeline.tracks, hasLength(2));
      expect(timeline.transitions, hasLength(1));
      expect(timeline.transitions.single.outputStartFrame, (176000 * 44100 / 1000).round());
      expect(timeline.transitions.single.durationFrames, (4000 * 44100 / 1000).round());
      expect(timeline.tracks[1].outputStartFrame, timeline.transitions.single.outputStartFrame);
      expect(timeline.totalFrames, ((176000 + 190000) * 44100 / 1000).round());
    });

    test('clamps fallback fade to the available source window', () {
      final raw = _manifest();
      final transition = Map<String, Object?>.from((raw['transitions'] as List).single as Map);
      transition['durationMs'] = 0;
      raw['transitions'] = [transition];
      final timeline = MixExportTimeline.build(
        MixExportManifest.fromJson(jsonEncode(raw)),
        fallbackCrossfadeMs: 6000,
      );

      // The outgoing track has only 4 seconds remaining after its cue.
      expect(timeline.transitions.single.fallback, isTrue);
      expect(timeline.transitions.single.durationFrames, (4000 * 44100 / 1000).round());
    });

    test('reconciles reversed incoming and outgoing cues on a middle track', () {
      final raw = _manifest();
      raw['tracks'] = [
        ...(raw['tracks'] as List),
        {
          'songId': 'c', 'title': 'C', 'artist': 'Artist C',
          'album': 'Album', 'sourceUri': 'content://media/c',
          'durationMs': 180000,
        },
      ];
      final first = Map<String, Object?>.from(
        (raw['transitions'] as List).single as Map,
      )..['incomingStartMs'] = 5000;
      final second = <String, Object?>{
        'outgoingSongId': 'b',
        'incomingSongId': 'c',
        'kind': 'phraseBlend',
        'outgoingStartMs': 1000,
        'incomingStartMs': 0,
        'durationMs': 4000,
        'confidence': 0.8,
        'fallback': false,
        'fallbackReason': '',
        'steps': [
          {'action': 'crossfade', 'atMs': 1000, 'parameters': <String, Object?>{}},
        ],
      };
      raw['transitions'] = [first, second];

      final manifest = MixExportManifest.fromJson(jsonEncode(raw));
      final timeline = MixExportTimeline.build(manifest);

      // The second candidate wanted to rewind track B from 5s to 1s.
      // The export schedule instead starts that transition at B's current
      // source cursor and marks it as a safe fallback.
      expect(timeline.tracks[1].sourceStartFrame, (5000 * 44100 / 1000).round());
      expect(timeline.transitions[1].outputStartFrame, timeline.transitions[0].outputEndFrame);
      expect(timeline.transitions[1].fallback, isTrue);
      expect(timeline.transitions[1].kind, 'safeCrossfade');
      expect(timeline.transitions[1].durationFrames, greaterThan(0));

      // The Dart-to-native contract must preserve the reconciled source frame;
      // native validation remains strict and must not see a backwards cue.
      final renderPlan = MixExportRenderPlan.fromTimeline(
        manifest: manifest,
        timeline: timeline,
      ).toMap();
      final nativeTracks = renderPlan['tracks'] as List;
      final nativeTransitions = renderPlan['transitions'] as List;
      expect((nativeTracks[1] as Map)['sourceStartFrame'],
          (5000 * 44100 / 1000).round());
      expect((nativeTransitions[1] as Map)['outgoingSourceStartFrame'],
          (9000 * 44100 / 1000).round());
      expect(timeline.transitions[1].outputStartFrame,
          greaterThanOrEqualTo(timeline.transitions[0].outputEndFrame));
    });

    test('moves a late in-bounds cue back to preserve a usable blend', () {
      final raw = _manifest();
      final transition = Map<String, Object?>.from(
        (raw['transitions'] as List).single as Map,
      )..['outgoingStartMs'] = 179000;
      raw['transitions'] = [transition];

      final timeline = MixExportTimeline.build(
        MixExportManifest.fromJson(jsonEncode(raw)),
      );

      expect(timeline.transitions.single.outputStartFrame,
          (178000 * 44100 / 1000).round());
      expect(timeline.transitions.single.durationFrames,
          (2000 * 44100 / 1000).round());
      expect(timeline.transitions.single.fallback, isTrue);
    });

    test('marks a shortened high-confidence transition as a safe fallback', () {
      final raw = _manifest();
      final transition = Map<String, Object?>.from(
        (raw['transitions'] as List).single as Map)
        ..['fallback'] = false
        ..['fallbackReason'] = ''
        ..['kind'] = 'phraseBlend'
        ..['steps'] = [
          {'action': 'crossfade', 'atMs': 176000, 'parameters': <String, Object?>{}},
        ]
        ..['durationMs'] = 6000;
      raw['transitions'] = [transition];

      final timeline = MixExportTimeline.build(
        MixExportManifest.fromJson(jsonEncode(raw)),
      );

      expect(timeline.transitions.single.durationFrames,
          (4000 * 44100 / 1000).round());
      expect(timeline.transitions.single.fallback, isTrue);
      expect(timeline.transitions.single.kind, 'safeCrossfade');
    });

    test('rejects a cue beyond the outgoing track', () {
      final raw = _manifest();
      final transition = Map<String, Object?>.from((raw['transitions'] as List).single as Map);
      transition['outgoingStartMs'] = 181000;
      raw['transitions'] = [transition];
      expect(
        () => MixExportTimeline.build(MixExportManifest.fromJson(jsonEncode(raw))),
        throwsFormatException,
      );
    });
  });
}
