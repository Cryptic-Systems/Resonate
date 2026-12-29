import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_gateway_protocol.dart';
import 'package:resonate/services/companion_model_contract.dart';

void main() {
  group('CompanionGatewayProtocol', () {
    test('encodes bounded text request and optional context', () {
      final request = CompanionModelRequest(
        userMessage: 'Explain this track.',
        contextRevision: 7,
        contextPayload: const {
          'schemaVersion': 1,
          'application': 'Resonate',
          'currentTrackTitle': 'Example',
        },
      );

      final encoded = CompanionGatewayProtocol.encodeRequest(
        request: request,
        requestId: 'req_123-abc',
        locale: 'en-GB',
      );
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;

      expect(decoded['contractVersion'], 1);
      expect(decoded['requestId'], 'req_123-abc');
      expect(decoded['message'], 'Explain this track.');
      expect(decoded['locale'], 'en-GB');
      expect(decoded['contextRevision'], 7);
      expect(decoded['context']['currentTrackTitle'], 'Example');
      expect(decoded.containsKey('allowedCapabilityIds'), isFalse);
    });

    test('omits empty context and rejects non-empty action scope', () {
      final request = CompanionModelRequest(
        userMessage: 'Hello',
        contextRevision: 0,
      );
      final decoded = jsonDecode(CompanionGatewayProtocol.encodeRequest(
        request: request,
        requestId: 'req-1',
      )) as Map<String, dynamic>;
      expect(decoded.containsKey('context'), isFalse);

      final actionScoped = CompanionModelRequest(
        userMessage: 'Hello',
        contextRevision: 0,
        allowedCapabilityIds: const {'playback.play_top_recommendation'},
      );
      expect(
        () => CompanionGatewayProtocol.encodeRequest(
          request: actionScoped,
          requestId: 'req-2',
        ),
        throwsArgumentError,
      );
    });

    test('rejects invalid request identifiers and locale tags', () {
      final request = CompanionModelRequest(
        userMessage: 'Hello',
        contextRevision: 0,
      );
      expect(
        () => CompanionGatewayProtocol.encodeRequest(
          request: request,
          requestId: 'invalid id',
        ),
        throwsArgumentError,
      );
      expect(
        () => CompanionGatewayProtocol.encodeRequest(
          request: request,
          requestId: 'req-1',
          locale: 'not_a_locale',
        ),
        throwsArgumentError,
      );
    });

    test('decodes matching text-only success response', () {
      final result = CompanionGatewayProtocol.decodeSuccess(
        jsonEncode({
          'contractVersion': 1,
          'requestId': 'req-1',
          'message': 'Here is the explanation.',
          'clarificationQuestion': null,
        }),
        expectedRequestId: 'req-1',
      );

      expect(result.message, 'Here is the explanation.');
      expect(result.clarificationQuestion, isNull);
    });

    test('decodes clarification and trims user-facing text', () {
      final result = CompanionGatewayProtocol.decodeSuccess(
        '''
        {
          "contractVersion": 1,
          "requestId": "req-2",
          "message": "  I can help.  ",
          "clarificationQuestion": "  Which track?  "
        }
        ''',
        expectedRequestId: 'req-2',
      );

      expect(result.message, 'I can help.');
      expect(result.clarificationQuestion, 'Which track?');
    });

    test('rejects action fields, extra fields and mismatched request IDs', () {
      final base = {
        'contractVersion': 1,
        'requestId': 'req-3',
        'message': 'No action.',
        'clarificationQuestion': null,
      };
      expect(
        () => CompanionGatewayProtocol.decodeSuccess(
          jsonEncode({...base, 'action': {'capabilityId': 'playback.pause'}}),
          expectedRequestId: 'req-3',
        ),
        throwsFormatException,
      );
      expect(
        () => CompanionGatewayProtocol.decodeSuccess(
          jsonEncode(base),
          expectedRequestId: 'req-other',
        ),
        throwsFormatException,
      );
      expect(
        () => CompanionGatewayProtocol.decodeSuccess(
          jsonEncode({...base, 'provider': 'vendor-model'}),
          expectedRequestId: 'req-3',
        ),
        throwsFormatException,
      );
    });

    test('rejects unsupported version and invalid response values', () {
      final base = {
        'contractVersion': 2,
        'requestId': 'req-4',
        'message': 'Hello',
        'clarificationQuestion': null,
      };
      expect(
        () => CompanionGatewayProtocol.decodeSuccess(
          jsonEncode(base),
          expectedRequestId: 'req-4',
        ),
        throwsFormatException,
      );
      expect(
        () => CompanionGatewayProtocol.decodeSuccess(
          jsonEncode({...base, 'contractVersion': 1, 'message': ' '}),
          expectedRequestId: 'req-4',
        ),
        throwsFormatException,
      );
    });

    test('decodes stable provider-neutral errors', () {
      final failure = CompanionGatewayProtocol.decodeFailure(
        '''
        {
          "contractVersion": 1,
          "requestId": "req-5",
          "error": {
            "code": "rate_limited",
            "message": "Please try again shortly."
          }
        }
        ''',
        expectedRequestId: 'req-5',
      );

      expect(failure.code, CompanionGatewayErrorCode.rateLimited);
      expect(failure.safeMessage, 'Please try again shortly.');
    });

    test('rejects unknown error codes and provider-specific error fields', () {
      const prefix = '''
        {
          "contractVersion": 1,
          "requestId": "req-6",
          "error": {
            "code": "provider_secret_error",
            "message": "Internal details"
          }
        }
      ''';
      expect(
        () => CompanionGatewayProtocol.decodeFailure(
          prefix,
          expectedRequestId: 'req-6',
        ),
        throwsFormatException,
      );
      expect(
        () => CompanionGatewayProtocol.decodeFailure(
          '''
          {
            "contractVersion": 1,
            "requestId": "req-6",
            "error": {
              "code": "gateway_unavailable",
              "message": "Unavailable",
              "providerBody": "secret"
            }
          }
          ''',
          expectedRequestId: 'req-6',
        ),
        throwsFormatException,
      );
    });

    test('rejects oversized response bodies', () {
      final oversized = jsonEncode({
        'contractVersion': 1,
        'requestId': 'req-7',
        'message': List.filled(16001, 'x').join(),
        'clarificationQuestion': null,
      });
      expect(
        () => CompanionGatewayProtocol.decodeSuccess(
          oversized,
          expectedRequestId: 'req-7',
        ),
        throwsFormatException,
      );
    });
  });
}
