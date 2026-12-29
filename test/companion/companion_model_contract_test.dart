import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_model_contract.dart';

void main() {
  const decoder = CompanionModelResponseDecoder();

  group('CompanionModelRequest', () {
    test('deep-freezes context and capability scope', () {
      final nested = <String, Object?>{'mode': 'driving'};
      final payload = <String, Object?>{'state': nested};
      final scope = <String>{'companion.explain_session'};
      final request = CompanionModelRequest(
        userMessage: 'Explain the current mode',
        contextRevision: 4,
        contextPayload: payload,
        allowedCapabilityIds: scope,
      );

      nested['mode'] = 'changed';
      payload['new'] = true;
      scope.add('mix.create');

      expect(request.contextPayload['new'], isNull);
      expect((request.contextPayload['state'] as Map)['mode'], 'driving');
      expect(request.allowedCapabilityIds, {'companion.explain_session'});
      expect(
        () => (request.contextPayload['state'] as Map)['mode'] = 'mutated',
        throwsUnsupportedError,
      );
    });

    test('rejects invalid user message, revision, and non-JSON context', () {
      expect(
        () => CompanionModelRequest(userMessage: ' ', contextRevision: 0),
        throwsArgumentError,
      );
      expect(
        () => CompanionModelRequest(userMessage: 'Hello', contextRevision: -1),
        throwsArgumentError,
      );
      expect(
        () => CompanionModelRequest(
          userMessage: 'Hello',
          contextRevision: 0,
          contextPayload: {'bad': Object()},
        ),
        throwsArgumentError,
      );
    });
  });

  group('CompanionModelResponseDecoder', () {
    test('decodes a grounded text-only response', () {
      final response = decoder.decode(
        '{"message":"Your current mode is Driving."}',
      );

      expect(response.message, 'Your current mode is Driving.');
      expect(response.clarificationQuestion, isNull);
      expect(response.actionProposal, isNull);
    });

    test('decodes a clarification without creating an action', () {
      final response = decoder.decode(
        '{"message":"I can help with that.","clarificationQuestion":"Which playlist do you mean?"}',
      );

      expect(response.clarificationQuestion, 'Which playlist do you mean?');
      expect(response.actionProposal, isNull);
    });

    test('decodes an implemented capability as an untrusted proposal only', () {
      final response = decoder.decode('''
        {
          "message": "I can explain the current session.",
          "action": {
            "capabilityId": "companion.explain_session",
            "arguments": {},
            "contextRevision": 12
          }
        }
      ''');

      expect(response.actionProposal?.capabilityId, 'companion.explain_session');
      expect(response.actionProposal?.contextRevision, 12);
      expect(response.actionProposal?.arguments, isEmpty);
      expect(
        () => response.actionProposal!.arguments['new'] = true,
        throwsUnsupportedError,
      );
    });

    test('rejects unknown and explicitly excluded capabilities', () {
      expect(
        () => decoder.decode('''
          {"message":"No.","action":{"capabilityId":"unknown.action","arguments":{},"contextRevision":1}}
        '''),
        throwsFormatException,
      );
      expect(
        () => decoder.decode('''
          {"message":"No.","action":{"capabilityId":"mix.create","arguments":{},"contextRevision":1}}
        '''),
        throwsFormatException,
      );
    });

    test('rejects arguments that do not match the capability schema', () {
      expect(
        () => decoder.decode('''
          {"message":"No.","action":{"capabilityId":"companion.explain_session","arguments":{"includeSummary":true},"contextRevision":1}}
        '''),
        throwsFormatException,
      );
      expect(
        () => decoder.decode('''
          {"message":"No.","action":{"capabilityId":"intelligence.adjust_exploration","arguments":{"direction":"sideways"},"contextRevision":1}}
        '''),
        throwsFormatException,
      );
      expect(
        () => decoder.decode('''
          {"message":"No.","action":{"capabilityId":"intelligence.adjust_exploration","arguments":{},"contextRevision":1}}
        '''),
        throwsFormatException,
      );
    });

    test('rejects unexpected envelope and action fields', () {
      expect(
        () => decoder.decode('{"message":"OK","tool":"run"}'),
        throwsFormatException,
      );
      expect(
        () => decoder.decode('''
          {"message":"OK","action":{"capabilityId":"companion.explain_session","arguments":{},"contextRevision":1,"executeNow":true}}
        '''),
        throwsFormatException,
      );
    });

    test('rejects malformed types, stale revision shape, and combined question/action', () {
      expect(() => decoder.decode('[]'), throwsFormatException);
      expect(() => decoder.decode('{"message":""}'), throwsFormatException);
      expect(
        () => decoder.decode('''
          {"message":"OK","action":{"capabilityId":"companion.explain_session","arguments":[],"contextRevision":1}}
        '''),
        throwsFormatException,
      );
      expect(
        () => decoder.decode('''
          {"message":"OK","clarificationQuestion":"Which one?","action":{"capabilityId":"companion.explain_session","arguments":{},"contextRevision":1}}
        '''),
        throwsFormatException,
      );
    });

    test('rejects oversized and deeply nested action arguments', () {
      expect(
        () => decoder.decode(jsonEncode({'message': List.filled(16001, 'x').join()})),
        throwsFormatException,
      );
      expect(
        () => decoder.decode('''
          {"message":"OK","action":{"capabilityId":"companion.explain_session","arguments":{"a":{"b":{"c":{"d":{"e":{"f":{"g":1}}}}}}},"contextRevision":1}}
        '''),
        throwsFormatException,
      );
    });
  });
}
