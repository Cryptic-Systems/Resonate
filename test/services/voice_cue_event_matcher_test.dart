import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/voice_cue_event_matcher.dart';

void main() {
  const matcher = VoiceCueEventMatcher();

  test('selects event-specific cue instead of a generic transition fallback', () {
    final selected = matcher.select(
      eventType: 'transition_outro_intro',
      entries: [
        {
          'id': 'generic.nice_transition',
          'runtimeEnabled': true,
          'eventTypes': ['transition_completed'],
          'eventMatchPriority': 10,
        },
        {
          'id': 'specific.smooth_handoff',
          'runtimeEnabled': true,
          'eventTypes': ['transition_outro_intro'],
          'eventMatchPriority': 90,
        },
      ],
    );
    expect(selected?['id'], 'specific.smooth_handoff');
  });

  test('uses higher priority when multiple cues match an event', () {
    final selected = matcher.select(
      eventType: 'transition_outro_intro',
      entries: [
        {
          'id': 'candidate.lower',
          'runtimeEnabled': true,
          'eventTypes': ['transition_outro_intro'],
          'eventMatchPriority': 20,
        },
        {
          'id': 'candidate.higher',
          'runtimeEnabled': true,
          'eventTypes': ['transition_outro_intro'],
          'eventMatchPriority': 80,
        },
      ],
    );
    expect(selected?['id'], 'candidate.higher');
  });

  test('prefers narrower event match when priorities tie', () {
    final selected = matcher.select(
      eventType: 'transition_outro_intro',
      entries: [
        {
          'id': 'candidate.broad',
          'runtimeEnabled': true,
          'eventTypes': ['transition_outro_intro', 'transition_completed'],
          'eventMatchPriority': 50,
        },
        {
          'id': 'candidate.exact',
          'runtimeEnabled': true,
          'eventTypes': ['transition_outro_intro'],
          'eventMatchPriority': 50,
        },
      ],
    );
    expect(selected?['id'], 'candidate.exact');
  });

  test('ignores disabled or nonmatching assets', () {
    expect(
      matcher.select(
        eventType: 'transition_outro_intro',
        entries: [
          {
            'id': 'disabled',
            'runtimeEnabled': false,
            'eventTypes': ['transition_outro_intro'],
            'eventMatchPriority': 100,
          },
          {
            'id': 'other_event',
            'runtimeEnabled': true,
            'eventTypes': ['track_completed'],
            'eventMatchPriority': 100,
          },
        ],
      ),
      isNull,
    );
  });

  test('rejects an empty event type', () {
    expect(matcher.select(eventType: '  ', entries: const []), isNull);
  });
}
