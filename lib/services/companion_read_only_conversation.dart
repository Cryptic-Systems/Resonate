import 'companion_context_assembler.dart';
import 'companion_model_contract.dart';

enum CompanionReadOnlyDenialReason {
  modelDisabled,
  modelConsentMissing,
  dataDisclosureNotApproved,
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
  }) async {
    if (!modelEnabled) {
      return const CompanionReadOnlyResult.denied(
        CompanionReadOnlyDenialReason.modelDisabled,
      );
    }
    if (!modelConsentGranted) {
      return const CompanionReadOnlyResult.denied(
        CompanionReadOnlyDenialReason.modelConsentMissing,
      );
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
      return const CompanionReadOnlyResult.denied(
        CompanionReadOnlyDenialReason.dataDisclosureNotApproved,
      );
    }

    final request = CompanionModelRequest(
      userMessage: userMessage,
      contextRevision: contextRevision,
      contextPayload: context.toModelPayload(disclosure: disclosure),
      allowedCapabilityIds: const <String>{},
    );

    try {
      final raw = await adapter.generate(request);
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
}
