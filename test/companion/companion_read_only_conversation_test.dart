import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_context_assembler.dart';
import 'package:resonate/services/companion_model_contract.dart';
import 'package:resonate/services/companion_read_only_conversation.dart';

class FakeCompanionModelAdapter implements CompanionModelAdapter {
  final String response;
  CompanionModelRequest? lastRequest;
  int calls = 0;
  void Function()? onGenerate;

  FakeCompanionModelAdapter(this.response, {this.onGenerate});

  @override
  String get providerId => 'test.fake';

  @override
  Future<String> generate(CompanionModelRequest request) async {
    calls++;
    lastRequest = request;
    onGenerate?.call();
    return response;
  }
}

void main() {
  group('CompanionReadOnlyConversationService', () {
    const contextAssembler = CompanionContextAssembler();

    test('does not call the model when disabled or consent is missing', () async {
      final adapter = FakeCompanionModelAdapter('{"message":"Hello."}');
      // The adapter is deliberately not invoked until both gates pass.
      final runtimeService = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput());

      final disabled = await runtimeService.respond(
        userMessage: 'Hello',
        contextRevision: 1,
        revalidateAuthorization: () async => true,
        currentContextRevision: () => 1,
        context: snapshot,
        modelEnabled: false,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
      );
      expect(disabled.denialReason, CompanionReadOnlyDenialReason.modelDisabled);

      final noConsent = await runtimeService.respond(
        userMessage: 'Hello',
        contextRevision: 1,
        revalidateAuthorization: () async => true,
        currentContextRevision: () => 1,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: false,
        dataDisclosureApproved: false,
      );
      expect(noConsent.denialReason,
          CompanionReadOnlyDenialReason.modelConsentMissing);
      expect(adapter.calls, 0);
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
        revalidateAuthorization: () async => true,
        currentContextRevision: () => 2,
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
        revalidateAuthorization: () async => true,
        currentContextRevision: () => 2,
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
        revalidateAuthorization: () async => true,
        currentContextRevision: () => 3,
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
        revalidateAuthorization: () async => true,
        currentContextRevision: () => 4,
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
        revalidateAuthorization: () async => true,
        currentContextRevision: () => 1,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
      );

      expect(result.success, isFalse);
      expect(result.denialReason,
          CompanionReadOnlyDenialReason.invalidModelResponse);
    });

    test('does not surface a response after consent is revoked in flight', () async {
      final adapter = FakeCompanionModelAdapter('{"message":"Sensitive response."}');
      final service = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput());
      var authorizationChecks = 0;

      final result = await service.respond(
        userMessage: 'Hello',
        contextRevision: 9,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
        revalidateAuthorization: () async => ++authorizationChecks == 1,
        currentContextRevision: () => 9,
      );

      expect(adapter.calls, 1);
      expect(authorizationChecks, 2);
      expect(result.success, isFalse);
      expect(result.message, isNull);
      expect(result.denialReason,
          CompanionReadOnlyDenialReason.authorizationChanged);
    });

    test('does not surface a response after context revision changes in flight', () async {
      var revision = 12;
      final adapter = FakeCompanionModelAdapter(
        '{"message":"Stale response."}',
        onGenerate: () => revision = 13,
      );
      final service = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput());

      final result = await service.respond(
        userMessage: 'What is happening?',
        contextRevision: 12,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
        revalidateAuthorization: () async => true,
        currentContextRevision: () => revision,
      );

      expect(result.success, isFalse);
      expect(result.message, isNull);
      expect(result.denialReason, CompanionReadOnlyDenialReason.contextChanged);
    });

    test('revalidates authorization before dispatch', () async {
      final adapter = FakeCompanionModelAdapter('{"message":"Should not run."}');
      final service = CompanionReadOnlyConversationService(adapter: adapter);
      final snapshot = contextAssembler.assemble(const CompanionContextInput());

      final result = await service.respond(
        userMessage: 'Hello',
        contextRevision: 14,
        context: snapshot,
        modelEnabled: true,
        modelConsentGranted: true,
        dataDisclosureApproved: false,
        revalidateAuthorization: () async => false,
        currentContextRevision: () => 14,
      );

      expect(result.denialReason,
          CompanionReadOnlyDenialReason.authorizationChanged);
      expect(adapter.calls, 0);
    });
  });
}
