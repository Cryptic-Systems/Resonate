import 'companion_context_assembler.dart';
import 'companion_model_contract.dart';

enum CompanionReadOnlyDenialReason {
  modelDisabled,
  modelConsentMissing,
  dataDisclosureNotApproved,
  authorizationChanged,
  contextChanged,
  actionProposalNotAllowed,
  invalidModelResponse,
}

/// Result of a text-only model interaction. It never contains an authorized
/// app action and does not expose a capability executor.
class CompanionReadOnlyResult {
  final bool success;
  final String? message;
  final String? clarificationQuestion;
  final CompanionReadOnlyDenialReason? denialReason;

  const CompanionReadOnlyResult._({
    required this.success,
    this.message,
    this.clarificationQuestion,
    this.denialReason,
  });

  const CompanionReadOnlyResult.success({
    required String message,
    String? clarificationQuestion,
  }) : this._(
          success: true,
          message: message,
          clarificationQuestion: clarificationQuestion,
        );

  const CompanionReadOnlyResult.denied(CompanionReadOnlyDenialReason reason)
      : this._(success: false, denialReason: reason);
}

/// First-stage model conversation: text and clarification only.
///
/// Context disclosure must be approved separately from enabling the model.
/// Capability scope is always empty, and any returned action is rejected.
/// The caller must revalidate live consent and context revision both before
/// dispatch and after the asynchronous model response. This prevents a result
/// from being surfaced after consent is revoked or its context becomes stale
/// while a request is in flight.
class CompanionReadOnlyConversationService {
  final CompanionModelAdapter adapter;
  final CompanionModelResponseDecoder decoder;

  const CompanionReadOnlyConversationService({
    required this.adapter,
    this.decoder = const CompanionModelResponseDecoder(),
  });

  Future<CompanionReadOnlyResult> respond({
    required String userMessage,
    required int contextRevision,
    required CompanionContextSnapshot context,
    CompanionContextDisclosure disclosure =
        const CompanionContextDisclosure(),
    required bool modelEnabled,
    required bool modelConsentGranted,
    required bool dataDisclosureApproved,
    required Future<bool> Function() revalidateAuthorization,
    required int Function() currentContextRevision,
  }) async {
    final initialDenial = _initialDenial(
      modelEnabled: modelEnabled,
      modelConsentGranted: modelConsentGranted,
      dataDisclosureApproved: dataDisclosureApproved,
      disclosure: disclosure,
    );
    if (initialDenial != null) {
      return CompanionReadOnlyResult.denied(initialDenial);
    }

    final beforeDispatch = await _revalidate(
      expectedRevision: contextRevision,
      revalidateAuthorization: revalidateAuthorization,
      currentContextRevision: currentContextRevision,
    );
    if (beforeDispatch != null) {
      return CompanionReadOnlyResult.denied(beforeDispatch);
    }

    final request = CompanionModelRequest(
      userMessage: userMessage,
      contextRevision: contextRevision,
      contextPayload: context.toModelPayload(disclosure: disclosure),
      allowedCapabilityIds: const <String>{},
    );

    try {
      final raw = await adapter.generate(request);
      // Consent or context may change while the adapter is awaiting the
      // gateway. Never surface a response that is no longer authorized.
      final afterResponse = await _revalidate(
        expectedRevision: contextRevision,
        revalidateAuthorization: revalidateAuthorization,
        currentContextRevision: currentContextRevision,
      );
      if (afterResponse != null) {
        return CompanionReadOnlyResult.denied(afterResponse);
      }

      final response = decoder.decode(raw);
      if (response.actionProposal != null) {
        return const CompanionReadOnlyResult.denied(
          CompanionReadOnlyDenialReason.actionProposalNotAllowed,
        );
      }
      return CompanionReadOnlyResult.success(
        message: response.message,
        clarificationQuestion: response.clarificationQuestion,
      );
    } on FormatException {
      return const CompanionReadOnlyResult.denied(
        CompanionReadOnlyDenialReason.invalidModelResponse,
      );
    }
  }

  static CompanionReadOnlyDenialReason? _initialDenial({
    required bool modelEnabled,
    required bool modelConsentGranted,
    required bool dataDisclosureApproved,
    required CompanionContextDisclosure disclosure,
  }) {
    if (!modelEnabled) return CompanionReadOnlyDenialReason.modelDisabled;
    if (!modelConsentGranted) {
      return CompanionReadOnlyDenialReason.modelConsentMissing;
    }
    final hasContextDisclosure = disclosure.currentTrackMetadata ||
        disclosure.playbackState ||
        disclosure.activeMode ||
        disclosure.audioConfiguration ||
        disclosure.sleepTimerState ||
        disclosure.libraryCounts ||
        disclosure.localIntelligenceState ||
        disclosure.listeningSessionSummary;
    if (hasContextDisclosure && !dataDisclosureApproved) {
      return CompanionReadOnlyDenialReason.dataDisclosureNotApproved;
    }
    return null;
  }

  static Future<CompanionReadOnlyDenialReason?> _revalidate({
    required int expectedRevision,
    required Future<bool> Function() revalidateAuthorization,
    required int Function() currentContextRevision,
  }) async {
    if (!await revalidateAuthorization()) {
      return CompanionReadOnlyDenialReason.authorizationChanged;
    }
    if (currentContextRevision() != expectedRevision) {
      return CompanionReadOnlyDenialReason.contextChanged;
    }
    return null;
  }
}
