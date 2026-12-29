import 'companion_capability_registry.dart';

enum CompanionExecutionMode {
  suggest,
  assist,
  autonomous,
}

enum CompanionPolicyDenialReason {
  modelConsentMissing,
  capabilityNotFound,
  capabilityNotImplemented,
  capabilityNotModelCallable,
  capabilityOutsideUserScope,
  modeInteractionBlocked,
  staleContext,
  suggestModeIsReadOnly,
  confirmationRequired,
  autonomousNotEnabled,
  autonomousRiskNotAllowed,
}

class CompanionPolicyRequest {
  final String capabilityId;
  final CompanionExecutionMode mode;
  final bool modelConsentGranted;
  final Set<String> allowedCapabilityIds;
  final bool modeAllowsInteraction;
  final int currentContextRevision;
  final int plannedContextRevision;
  final bool userConfirmed;
  final bool autonomousEnabled;

  const CompanionPolicyRequest({
    required this.capabilityId,
    this.mode = CompanionExecutionMode.suggest,
    this.modelConsentGranted = false,
    this.allowedCapabilityIds = const {},
    this.modeAllowsInteraction = false,
    required this.currentContextRevision,
    required this.plannedContextRevision,
    this.userConfirmed = false,
    this.autonomousEnabled = false,
  });
}

class CompanionPolicyDecision {
  final bool allowed;
  final CompanionPolicyDenialReason? denialReason;
  final CompanionCapability? capability;

  const CompanionPolicyDecision._({
    required this.allowed,
    required this.denialReason,
    required this.capability,
  });

  const CompanionPolicyDecision.allow(CompanionCapability capability)
      : this._(allowed: true, denialReason: null, capability: capability);

  const CompanionPolicyDecision.deny(
    CompanionPolicyDenialReason reason, {
    CompanionCapability? capability,
  }) : this._(
          allowed: false,
          denialReason: reason,
          capability: capability,
        );
}

/// Independent default-deny authorization gate.
///
/// This class only authorizes a reviewed capability. It never invokes an
/// executor, interprets arbitrary model text as code, or requests permissions.
class CompanionPolicyGate {
  final List<CompanionCapability> capabilities;

  const CompanionPolicyGate({
    this.capabilities = CompanionCapabilityRegistry.all,
  });

  CompanionPolicyDecision evaluate(CompanionPolicyRequest request) {
    if (!request.modelConsentGranted) {
      return const CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.modelConsentMissing,
      );
    }

    CompanionCapability? capability;
    for (final candidate in capabilities) {
      if (candidate.id == request.capabilityId) {
        capability = candidate;
        break;
      }
    }
    if (capability == null) {
      return const CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.capabilityNotFound,
      );
    }

    if (capability.status != CompanionCapabilityStatus.implemented) {
      return CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.capabilityNotImplemented,
        capability: capability,
      );
    }
    if (!capability.modelCallable) {
      return CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.capabilityNotModelCallable,
        capability: capability,
      );
    }
    if (!request.allowedCapabilityIds.contains(capability.id)) {
      return CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.capabilityOutsideUserScope,
        capability: capability,
      );
    }
    if (!request.modeAllowsInteraction) {
      return CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.modeInteractionBlocked,
        capability: capability,
      );
    }
    if (request.currentContextRevision != request.plannedContextRevision) {
      return CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.staleContext,
        capability: capability,
      );
    }
    if (request.mode == CompanionExecutionMode.suggest) {
      return CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.suggestModeIsReadOnly,
        capability: capability,
      );
    }
    if (request.mode == CompanionExecutionMode.autonomous) {
      if (!request.autonomousEnabled) {
        return CompanionPolicyDecision.deny(
          CompanionPolicyDenialReason.autonomousNotEnabled,
          capability: capability,
        );
      }
      if (capability.risk != CompanionCapabilityRisk.reversible ||
          capability.confirmation != CompanionConfirmation.none) {
        return CompanionPolicyDecision.deny(
          CompanionPolicyDenialReason.autonomousRiskNotAllowed,
          capability: capability,
        );
      }
    } else if (capability.confirmation != CompanionConfirmation.none &&
        !request.userConfirmed) {
      return CompanionPolicyDecision.deny(
        CompanionPolicyDenialReason.confirmationRequired,
        capability: capability,
      );
    }

    return CompanionPolicyDecision.allow(capability);
  }
}
