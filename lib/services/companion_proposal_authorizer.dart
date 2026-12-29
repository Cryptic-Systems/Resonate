import 'companion_capability_argument_schema.dart';
import 'companion_model_contract.dart';
import 'companion_policy_gate.dart';

enum CompanionProposalDenialStage {
  validation,
  policy,
}

class CompanionProposalAuthorization {
  final bool allowed;
  final CompanionProposalDenialStage? denialStage;
  final CompanionProposalDenialReason? validationReason;
  final CompanionPolicyDenialReason? policyReason;
  final String? detail;

  const CompanionProposalAuthorization._({
    required this.allowed,
    this.denialStage,
    this.validationReason,
    this.policyReason,
    this.detail,
  });

  const CompanionProposalAuthorization.allow()
      : this._(allowed: true);

  const CompanionProposalAuthorization.validationDenied(
    CompanionProposalValidation validation,
  ) : this._(
          allowed: false,
          denialStage: CompanionProposalDenialStage.validation,
          validationReason: validation.denialReason,
          detail: validation.detail,
        );

  const CompanionProposalAuthorization.policyDenied(
    CompanionPolicyDecision decision,
  ) : this._(
          allowed: false,
          denialStage: CompanionProposalDenialStage.policy,
          policyReason: decision.denialReason,
        );
}

/// Composes proposal validation and the independent policy gate.
///
/// This is an authorization-only boundary. It deliberately has no executor
/// dependency and cannot mutate playback, library, Intelligence, or Psychic.
class CompanionProposalAuthorizer {
  final CompanionModelProposalValidator validator;
  final CompanionPolicyGate policyGate;

  const CompanionProposalAuthorizer({
    this.validator = const CompanionModelProposalValidator(),
    this.policyGate = const CompanionPolicyGate(),
  });

  CompanionProposalAuthorization authorize({
    required CompanionModelActionProposal proposal,
    required int currentContextRevision,
    required Set<String> requestCapabilityScope,
    required CompanionExecutionMode mode,
    required bool modelConsentGranted,
    required bool modeAllowsInteraction,
    bool userConfirmed = false,
    bool autonomousEnabled = false,
  }) {
    final validation = validator.validate(
      capabilityId: proposal.capabilityId,
      arguments: proposal.arguments,
      proposalContextRevision: proposal.contextRevision,
      currentContextRevision: currentContextRevision,
      requestCapabilityScope: requestCapabilityScope,
    );
    if (!validation.valid) {
      return CompanionProposalAuthorization.validationDenied(validation);
    }

    final decision = policyGate.evaluate(CompanionPolicyRequest(
      capabilityId: proposal.capabilityId,
      mode: mode,
      modelConsentGranted: modelConsentGranted,
      allowedCapabilityIds: requestCapabilityScope,
      modeAllowsInteraction: modeAllowsInteraction,
      currentContextRevision: currentContextRevision,
      plannedContextRevision: proposal.contextRevision,
      userConfirmed: userConfirmed,
      autonomousEnabled: autonomousEnabled,
    ));
    if (!decision.allowed) {
      return CompanionProposalAuthorization.policyDenied(decision);
    }
    return const CompanionProposalAuthorization.allow();
  }
}
