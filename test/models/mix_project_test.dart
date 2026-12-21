import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/dj_engine/core/dj_types.dart';
import 'package:resonate/models/mix_project.dart';

void main() {
  final created = DateTime.utc(2026, 12, 19, 7);

  MixProjectTrack track(String id, String songId) => MixProjectTrack(
    id: id, songId: songId, title: 'Title $songId', artist: 'Artist',
    album: 'Album', durationMs: 240000,
    timelineStartMs: id == 'occurrence-b' ? 232000 : null,
  );

  test('round-trips an editable manual project and its complete structure', () {
    final project = MixProject(
      id: 'project-1', name: 'First mix', createdAt: created,
      creationMode: MixCreationMode.manual, revision: 3,
      tracks: [track('occurrence-a', 'song-a'), track('occurrence-b', 'song-b')],
      transitions: [
        MixProjectTransition(
          id: 'transition-a-b', outgoingTrackId: 'occurrence-a',
          incomingTrackId: 'occurrence-b', kind: DjTransitionKind.phraseBlend,
          startMs: 120000, durationMs: 8000, locked: true,
          overrides: {'bassSwap': true, 'filterCutoffHz': 1800},
          sfxCues: const [
            MixProjectSfxCue(
              assetId: 'whooshes-whoosh-medium-medium-f044a68bb4',
              offsetMs: 1200,
              gain: 0.06,
              fadeInMs: 240,
              fadeOutMs: 360,
            ),
          ],
        ),
      ],
      automation: [
        MixAutomationLane(
          id: 'automation-1', targetId: 'transition-a-b',
          parameter: 'outgoingGain',
          points: const [
            MixAutomationPoint(timeMs: 0, value: 1),
            MixAutomationPoint(timeMs: 8000, value: 0),
          ],
        ),
      ],
      settings: const MixProjectSettings(
        beatMatch: true, phraseAlign: true, normalize: true,
        peakCeilingDb: -1.2,
        crossfadeCurve: 'ease_in_out',
      ),
      rendererVersion: 'dsp-contract-1',
      exportIds: ['export-1'],
    );

    final restored = MixProject.fromJson(project.toJson());
    expect(restored.id, project.id);
    expect(restored.creationMode, MixCreationMode.manual);
    expect(restored.revision, 3);
    expect(restored.tracks.map((value) => value.id).toList(),
        ['occurrence-a', 'occurrence-b']);
    expect(restored.tracks.last.timelineStartMs, 232000);
    expect(restored.tracks.first.timelineStartMs, isNull);
    expect(restored.transitions.single.kind, DjTransitionKind.phraseBlend);
    expect(restored.transitions.single.overrides['filterCutoffHz'], 1800);
    expect(restored.transitions.single.sfxCues.single.assetId,
        'whooshes-whoosh-medium-medium-f044a68bb4');
    expect(restored.transitions.single.sfxCues.single.offsetMs, 1200);
    expect(restored.transitions.single.sfxCues.single.gain, 0.06);
    expect(restored.transitions.single.sfxCues.single.fadeInMs, 240);
    expect(restored.transitions.single.sfxCues.single.fadeOutMs, 360);
    expect(restored.transitions.single.sfxCues.single.enabled, isTrue);
    expect(restored.automation.single.points.last.value, 0);
    expect(restored.settings.beatMatch, isTrue);
    expect(restored.settings.crossfadeCurve, 'ease_in_out');
    expect(restored.exportIds, ['export-1']);
    expect(restored.createdAt.isUtc, isTrue);
  });


  test('automation lane points are immutable project snapshot data', () {
    final sourcePoints = <MixAutomationPoint>[
      const MixAutomationPoint(timeMs: 0, value: 1),
      const MixAutomationPoint(timeMs: 8000, value: 0),
    ];
    final lane = MixAutomationLane(
      id: 'immutable-lane',
      targetId: 'global',
      parameter: 'masterGain',
      points: sourcePoints,
    );
    final project = MixProject(
      id: 'immutable-project',
      name: 'Immutable automation',
      createdAt: created,
      automation: [lane],
    );
    final savedJson = project.toJson();

    // Mutating the caller-owned list must not mutate the lane snapshot.
    sourcePoints.clear();
    expect(lane.points, hasLength(2));
    expect(project.toJson(), savedJson);

    // Consumers cannot mutate a validated project through a nested list.
    expect(
      () => lane.points.add(
        const MixAutomationPoint(timeMs: 9000, value: 0.5),
      ),
      throwsUnsupportedError,
    );
    expect(project.toJson(), savedJson);
  });

  test('defaults older v1 settings without a crossfade curve to equal power', () {
    final project = MixProject(
      id: 'legacy-settings', name: 'Legacy settings', createdAt: created,
    );
    final json = Map<String, dynamic>.from(jsonDecode(project.toJson()) as Map);
    (json['settings'] as Map).remove('crossfadeCurve');

    final restored = MixProject.fromJson(jsonEncode(json));
    expect(restored.schemaVersion, MixProject.currentSchemaVersion);
    expect(restored.settings.crossfadeCurve, 'equal_power');
  });

  test('rejects unsupported global crossfade curves', () {
    expect(
      () => MixProject(
        id: 'bad-curve', name: 'Bad curve', createdAt: created,
        settings: const MixProjectSettings(crossfadeCurve: 'sine-ish'),
      ),
      throwsFormatException,
    );
  });

  test('loads older projects that do not contain transition SFX cues', () {
    final project = MixProject(
      id: 'legacy-no-sfx', name: 'Legacy', createdAt: created,
      tracks: [track('a', 'song-a'), track('b', 'song-b')],
      transitions: [
        MixProjectTransition(id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b'),
      ],
    );
    final json = Map<String, dynamic>.from(jsonDecode(project.toJson()) as Map);
    (json['transitions'] as List).single.remove('sfxCues');
    final restored = MixProject.fromJson(jsonEncode(json));
    expect(restored.transitions.single.sfxCues, isEmpty);
  });

  test('defaults legacy SFX cues without fade fields to an unmodified envelope', () {
    final project = MixProject(
      id: 'legacy-cue-fades', name: 'Legacy cue', createdAt: created,
      tracks: [track('a', 'song-a'), track('b', 'song-b')],
      transitions: [
        MixProjectTransition(
          id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b',
          sfxCues: const [MixProjectSfxCue(assetId: 'valid-id')],
        ),
      ],
    );
    final json = Map<String, dynamic>.from(jsonDecode(project.toJson()) as Map);
    final cue = ((json['transitions'] as List).single as Map)['sfxCues'] as List;
    (cue.single as Map).remove('fadeInMs');
    (cue.single as Map).remove('fadeOutMs');
    final restored = MixProject.fromJson(jsonEncode(json));
    expect(restored.transitions.single.sfxCues.single.fadeInMs, 0);
    expect(restored.transitions.single.sfxCues.single.fadeOutMs, 0);
  });

  test('rejects invalid transition SFX positions, gain, and excessive cue count', () {
    MixProjectTransition transition(List<MixProjectSfxCue> cues) =>
        MixProjectTransition(
          id: 'ab', outgoingTrackId: 'a', incomingTrackId: 'b',
          durationMs: 5000, sfxCues: cues,
        );
    void expectInvalid(List<MixProjectSfxCue> cues) {
      expect(() => MixProject(
        id: 'bad-sfx', name: 'Bad SFX', createdAt: created,
        tracks: [track('a', 'song-a'), track('b', 'song-b')],
        transitions: [transition(cues)],
      ), throwsFormatException);
    }

    expectInvalid(const [MixProjectSfxCue(assetId: 'invalid id')]);
    expectInvalid(const [MixProjectSfxCue(assetId: 'valid-id', offsetMs: 5000)]);
    expectInvalid(const [MixProjectSfxCue(assetId: 'valid-id', gain: 0.13)]);
    expectInvalid(const [MixProjectSfxCue(assetId: 'valid-id', fadeInMs: -1)]);
    expectInvalid(const [MixProjectSfxCue(assetId: 'valid-id', fadeInMs: 6000, fadeOutMs: 5000)]);
    expectInvalid(const [
      MixProjectSfxCue(assetId: 'valid-one'),
      MixProjectSfxCue(assetId: 'valid-two'),
      MixProjectSfxCue(assetId: 'valid-three'),
      MixProjectSfxCue(assetId: 'valid-four'),
      MixProjectSfxCue(assetId: 'valid-five'),
    ]);
  });

  test('allows the same library song more than once using occurrence IDs', () {
    final project = MixProject(
      id: 'repeat-project', name: 'Repeat', createdAt: created,
      tracks: [track('opening', 'same-song'), track('encore', 'same-song')],
      transitions: [
        MixProjectTransition(
          id: 'repeat-transition', outgoingTrackId: 'opening',
          incomingTrackId: 'encore',
        ),
      ],
    );
    expect(project.tracks.map((value) => value.songId).toSet(), {'same-song'});
    expect(project.tracks.map((value) => value.id).toSet().length, 2);
  });

  test('allows an incomplete empty draft to be saved', () {
    final project = MixProject(
      id: 'empty-draft', name: 'Untitled draft', createdAt: created,
    );
    expect(MixProject.fromJson(project.toJson()).tracks, isEmpty);
  });

  test('rejects duplicate occurrence IDs', () {
    expect(() => MixProject(
      id: 'bad', name: 'Bad', createdAt: created,
      tracks: [track('duplicate', 'song-a'), track('duplicate', 'song-b')],
    ), throwsFormatException);
  });

  test('rejects transition IDs that collide with track occurrence IDs', () {
    expect(() => MixProject(
      id: 'cross-kind-id-collision',
      name: 'Ambiguous IDs',
      createdAt: created,
      tracks: [track('shared-id', 'song-a'), track('b', 'song-b')],
      transitions: [
        MixProjectTransition(
          id: 'shared-id',
          outgoingTrackId: 'shared-id',
          incomingTrackId: 'b',
        ),
      ],
      automation: [
        MixAutomationLane(
          id: 'lane',
          targetId: 'shared-id',
          parameter: 'gain',
          points: const [MixAutomationPoint(timeMs: 0, value: 1)],
        ),
      ],
    ), throwsFormatException);
  });

  test('rejects transitions that no longer connect adjacent ordered tracks', () {
    expect(() => MixProject(
      id: 'bad-order', name: 'Bad order', createdAt: created,
      tracks: [track('a', 'song-a'), track('b', 'song-b'), track('c', 'song-c')],
      transitions: [
        MixProjectTransition(
          id: 'a-c', outgoingTrackId: 'a', incomingTrackId: 'c',
        ),
      ],
    ), throwsFormatException);
  });

  test('rejects source cues outside the source duration', () {
    expect(() => MixProject(
      id: 'bad-cue', name: 'Bad cue', createdAt: created,
      tracks: [
        MixProjectTrack(
          id: 'a', songId: 'song-a', title: 'A', artist: 'Artist',
          album: 'Album', durationMs: 10000, cueInMs: 9000, cueOutMs: 12000,
        ),
      ],
    ), throwsFormatException);
  });

  test('rejects unordered automation points and unknown targets', () {
    expect(() => MixProject(
      id: 'bad-automation', name: 'Bad automation', createdAt: created,
      tracks: [track('a', 'song-a')],
      automation: [
        MixAutomationLane(
          id: 'lane', targetId: 'a', parameter: 'gain',
          points: const [
            MixAutomationPoint(timeMs: 100, value: 1),
            MixAutomationPoint(timeMs: 100, value: 0),
          ],
        ),
      ],
    ), throwsFormatException);

    expect(() => MixProject(
      id: 'bad-target', name: 'Bad target', createdAt: created,
      automation: [
        MixAutomationLane(
          id: 'lane', targetId: 'missing', parameter: 'gain',
          points: const [MixAutomationPoint(timeMs: 0, value: 1)],
        ),
      ],
    ), throwsFormatException);
  });

  test('rejects unknown schema versions and malformed JSON', () {
    final project = MixProject(id: 'v1', name: 'V1', createdAt: created);
    final map = Map<String, dynamic>.from(
      // The JSON round-trip intentionally tests the persisted document boundary.
      project.toJson().isEmpty ? {} : _decode(project.toJson()),
    )..['schemaVersion'] = 99;
    expect(() => MixProject.fromJson(_encode(map)), throwsFormatException);
    expect(() => MixProject.fromJson('{not json'), throwsFormatException);
  });
}

Map<String, dynamic> _decode(String raw) =>
    Map<String, dynamic>.from(_jsonDecode(raw) as Map);
String _encode(Object value) => _jsonEncode(value);
dynamic _jsonDecode(String value) => jsonDecode(value);
String _jsonEncode(Object value) => jsonEncode(value);
