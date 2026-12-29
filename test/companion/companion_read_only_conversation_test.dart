import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_context_assembler.dart';
import 'package:resonate/services/companion_model_contract.dart';
import 'package:resonate/services/companion_read_only_conversation.dart';

class FakeCompanionModelAdapter implements CompanionModelAdapter {
  final String response;
  CompanionModelRequest? lastRequest;
  int calls = 0;

  FakeCompanionModelAdapter(this.response);

  @override
  String get providerId => 'test.fake';

  @override
  Future<String> generate(CompanionModelRequest request) async {
    calls++;
    lastRequest = request;
    return response;
  }
}

void main() {
  group('CompanionReadOnlyConversationService', () {
    const contextAssembler = CompanionContextAssembler();

    test('does not call the model when disabled or consent is missing', () async {
      final adapter = FakeCompanionModelAdapter('{"message":"Hello."}');
      const service = CompanionReadOnlyConversationService(adapter: _UnusedAdapter());
      // Use a runtime adapter for the assertions below.
      final runtimeService = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput());

      final disabled = await runtimeService.respond(
        userMessage: 'Hello',
        contextRevision: 1,
        context: snapshot,
        modelEnabled: false,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
      );
      expect(disabled.denialReason, CompanionReadOnlyDenialReason.modelDisabled);

      final noConsent = await runtimeService.respond(
        userMessage: 'Hello',
        contextRevision: 1,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: false,
        dataDisclosureApproved: false,
      );
      expect(noConsent.denialReason,
          CompanionReadOnlyDenialReason.modelConsentMissing);
      expect(adapter.calls, 0);
      expect(service.adapter.providerId, 'test.unused');
    });

    test('requires separate approval before disclosing personal context', () async {
      final adapter = FakeCompanionModelAdapter('{"message":"Playing music."}');
      final service = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput(
        currentTrackTitle: 'Example Track',
        currentTrackArtist: 'Example Artist',
      ));

      final denied = await service.respond(
        userMessage: 'What is playing?',
        contextRevision: 2,
        context: snapshot,
        disclosure: const CompanionContextDisclosure(
          currentTrackMetadata: true,
        ),
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
      );
      expect(denied.denialReason,
          CompanionReadOnlyDenialReason.dataDisclosureNotApproved);
      expect(adapter.calls, 0);

      final allowed = await service.respond(
        userMessage: 'What is playing?',
        contextRevision: 2,
        context: snapshot,
        disclosure: const CompanionContextDisclosure(
          currentTrackMetadata: true,
        ),
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: true,
      );
      expect(allowed.success, isTrue);
      expect(adapter.lastRequest!.contextPayload['currentTrackTitle'],
          'Example Track');
      expect(adapter.lastRequest!.contextPayload['currentTrackArtist'],
          'Example Artist');
    });

    test('text-only request has an empty capability scope and accepts text', () async {
      final adapter = FakeCompanionModelAdapter('{"message":"Hello from Companion."}');
      final service = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput());

      final result = await service.respond(
        userMessage: 'Hello',
        contextRevision: 3,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
      );

      expect(result.success, isTrue);
      expect(result.message, 'Hello from Companion.');
      expect(adapter.lastRequest!.allowedCapabilityIds, isEmpty);
      expect(adapter.lastRequest!.contextPayload.keys,
          containsAll(['schemaVersion', 'application']));
      expect(adapter.lastRequest!.contextPayload.keys,
          isNot(contains('currentTrackTitle')));
    });

    test('rejects model action proposals even when response is otherwise valid', () async {
      final adapter = FakeCompanionModelAdapter('''
        {"message":"I will play it.","action":{
          "capabilityId":"companion.explain_session",
          "arguments":{},
          "contextRevision":4
        }}
      ''');
      final service = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput());

      final result = await service.respond(
        userMessage: 'Do something',
        contextRevision: 4,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
      );

      expect(result.success, isFalse);
      expect(result.denialReason,
          CompanionReadOnlyDenialReason.actionProposalNotAllowed);
      expect(adapter.lastRequest!.allowedCapabilityIds, isEmpty);
    });

    test('rejects malformed model response envelopes', () async {
      final adapter = FakeCompanionModelAdapter('not-json');
      final service = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput());

      final result = await service.respond(
        userMessage: 'Hello',
        contextRevision: 1,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
      );

      expect(result.success, isFalse);
      expect(result.denialReason,
          CompanionReadOnlyDenialReason.invalidModelResponse);
    });
  });
}

class _UnusedAdapter implements CompanionModelAdapter {
  @override
  String get providerId => 'test.unused';

  @override
  Future<String> generate(CompanionModelRequest request) async =>
      '{"message":"unused"}';
}
