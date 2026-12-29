import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_capability_argument_schema.dart';
import 'package:resonate/services/companion_capability_registry.dart';
import 'package:resonate/services/companion_model_contract.dart';
import 'package:resonate/services/companion_policy_gate.dart';
import 'package:resonate/services/companion_proposal_authorizer.dart';

const assistCapability = CompanionCapability(
  id: 'companion.explain_session',
  domain: 'listening_intelligence',
  name: 'Explain listening session',
  description: 'Test read-only capability.',
  status: CompanionCapabilityStatus.implemented,
  risk: CompanionCapabilityRisk.readOnly,
  confirmation: CompanionConfirmation.none,
  availableOffline: true,
  legacyLocalAction: false,
  modelCallable: true,
  evidence: 'Test-only capability fixture',
);

const confirmedCapability = CompanionCapability(
  id: 'playback.play_similar_tracks',
  domain: 'playback_and_queue',
  name: 'Play similar tracks',
  description: 'Test confirmed action.',
  status: CompanionCapabilityStatus.implemented,
  risk: CompanionCapabilityRisk.reversible,
  confirmation: CompanionConfirmation.beforeExecution,
  availableOffline: true,
  legacyLocalAction: false,
  modelCallable: true,
  evidence: 'Test-only capability fixture',
);

CompanionModelActionProposal decodeProposal(String id, int revision) {
  final response = const CompanionModelResponseDecoder().decode('''
    {"message":"I can do that.","action":{
      "capabilityId":"$id","arguments":{},"contextRevision":$revision
    }}
  ''');
  return response.actionProposal!;
}

void main() {
  group('CompanionProposalAuthorizer', () {
    test('requires validated scope and fresh context before policy evaluation', () {
      const authorizer = CompanionProposalAuthorizer(
        policyGate: CompanionPolicyGate(capabilities: [assistCapability]),
      );
      final proposal = decodeProposal('companion.explain_session', 4);

      final outOfScope = authorizer.authorize(
        proposal: proposal,
        currentContextRevision: 4,
        requestCapabilityScope: const {},
        mode: CompanionExecutionMode.assist,
        modelConsentGranted: true,
        modeAllowsInteraction: true,
      );
      expect(outOfScope.allowed, isFalse);
      expect(outOfScope.denialStage, CompanionProposalDenialStage.validation);
      expect(outOfScope.validationReason,
          CompanionProposalDenialReason.capabilityNotInRequestScope);

      final stale = authorizer.authorize(
        proposal: proposal,
        currentContextRevision: 5,
        requestCapabilityScope: const {'companion.explain_session'},
        mode: CompanionExecutionMode.assist,
        modelConsentGranted: true,
        modeAllowsInteraction: true,
      );
      expect(stale.allowed, isFalse);
      expect(stale.validationReason, CompanionProposalDenialReason.staleContext);
    });

    test('policy gate independently requires consent and interaction mode', () {
      const authorizer = CompanionProposalAuthorizer(
        policyGate: CompanionPolicyGate(capabilities: [assistCapability]),
      );
      final proposal = decodeProposal('companion.explain_session', 2);

      final noConsent = authorizer.authorize(
        proposal: proposal,
        currentContextRevision: 2,
        requestCapabilityScope: const {'companion.explain_session'},
        mode: CompanionExecutionMode.assist,
        modelConsentGranted: false,
        modeAllowsInteraction: true,
      );
      expect(noConsent.denialStage, CompanionProposalDenialStage.policy);
      expect(noConsent.policyReason, CompanionPolicyDenialReason.modelConsentMissing);

      final blocked = authorizer.authorize(
        proposal: proposal,
        currentContextRevision: 2,
        requestCapabilityScope: const {'companion.explain_session'},
        mode: CompanionExecutionMode.assist,
        modelConsentGranted: true,
        modeAllowsInteraction: false,
      );
      expect(blocked.policyReason, CompanionPolicyDenialReason.modeInteractionBlocked);
    });

    test('suggest mode cannot authorize action proposals', () {
      const authorizer = CompanionProposalAuthorizer(
        policyGate: CompanionPolicyGate(capabilities: [assistCapability]),
      );
      final result = authorizer.authorize(
        proposal: decodeProposal('companion.explain_session', 1),
        currentContextRevision: 1,
        requestCapabilityScope: const {'companion.explain_session'},
        mode: CompanionExecutionMode.suggest,
        modelConsentGranted: true,
        modeAllowsInteraction: true,
      );
      expect(result.allowed, isFalse);
      expect(result.policyReason, CompanionPolicyDenialReason.suggestModeIsReadOnly);
    });

    test('assist authorization still requires explicit confirmation for actions', () {
      const authorizer = CompanionProposalAuthorizer(
        policyGate: CompanionPolicyGate(capabilities: [confirmedCapability]),
      );
      final proposal = decodeProposal('playback.play_similar_tracks', 9);

      final unconfirmed = authorizer.authorize(
        proposal: proposal,
        currentContextRevision: 9,
        requestCapabilityScope: const {'playback.play_similar_tracks'},
        mode: CompanionExecutionMode.assist,
        modelConsentGranted: true,
        modeAllowsInteraction: true,
      );
      expect(unconfirmed.allowed, isFalse);
      expect(unconfirmed.policyReason,
          CompanionPolicyDenialReason.confirmationRequired);

      final confirmed = authorizer.authorize(
        proposal: proposal,
        currentContextRevision: 9,
        requestCapabilityScope: const {'playback.play_similar_tracks'},
        mode: CompanionExecutionMode.assist,
        modelConsentGranted: true,
        modeAllowsInteraction: true,
        userConfirmed: true,
      );
      expect(confirmed.allowed, isTrue);
    });

    test('production registry remains closed even with valid consent and scope', () {
      const authorizer = CompanionProposalAuthorizer();
      final result = authorizer.authorize(
        proposal: decodeProposal('companion.explain_session', 3),
        currentContextRevision: 3,
        requestCapabilityScope: const {'companion.explain_session'},
        mode: CompanionExecutionMode.assist,
        modelConsentGranted: true,
        modeAllowsInteraction: true,
      );
      expect(result.allowed, isFalse);
      expect(result.policyReason,
          CompanionPolicyDenialReason.capabilityNotModelCallable);
    });
  });
}
