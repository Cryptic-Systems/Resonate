import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_capability_registry.dart';
import 'package:resonate/services/companion_policy_gate.dart';

const executableCapability = CompanionCapability(
  id: 'test.reversible_action',
  domain: 'test',
  name: 'Test reversible action',
  description: 'Test-only reviewed action.',
  status: CompanionCapabilityStatus.implemented,
  risk: CompanionCapabilityRisk.reversible,
  confirmation: CompanionConfirmation.beforeExecution,
  availableOffline: true,
  legacyLocalAction: false,
  modelCallable: true,
  evidence: 'Policy gate unit test fixture',
);

const autonomousCapability = CompanionCapability(
  id: 'test.autonomous_reversible_action',
  domain: 'test',
  name: 'Test autonomous reversible action',
  description: 'Test-only bounded autonomous action.',
  status: CompanionCapabilityStatus.implemented,
  risk: CompanionCapabilityRisk.reversible,
  confirmation: CompanionConfirmation.none,
  availableOffline: true,
  legacyLocalAction: false,
  modelCallable: true,
  evidence: 'Policy gate unit test fixture',
);

void main() {
  group('CompanionPolicyGate', () {
    test('production registry remains closed to model execution by default', () {
      const gate = CompanionPolicyGate();
      for (final capability in CompanionCapabilityRegistry.all) {
        if (capability.status != CompanionCapabilityStatus.implemented) continue;
        final decision = gate.evaluate(CompanionPolicyRequest(
          capabilityId: capability.id,
          modelConsentGranted: true,
          allowedCapabilityIds: {capability.id},
          mode: CompanionExecutionMode.assist,
          modeAllowsInteraction: true,
          currentContextRevision: 1,
          plannedContextRevision: 1,
          userConfirmed: true,
        ));
        expect(decision.allowed, isFalse, reason: capability.id);
        expect(
          decision.denialReason,
          CompanionPolicyDenialReason.capabilityNotModelCallable,
          reason: capability.id,
        );
      }
    });

    test('denies model requests without separate model consent', () {
      const gate = CompanionPolicyGate();
      final decision = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'playback.play_top_recommendation',
        currentContextRevision: 1,
        plannedContextRevision: 1,
      ));

      expect(decision.allowed, isFalse);
      expect(
        decision.denialReason,
        CompanionPolicyDenialReason.modelConsentMissing,
      );
    });

    test('denies unknown capabilities', () {
      const gate = CompanionPolicyGate();
      final decision = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'not.registered',
        modelConsentGranted: true,
        currentContextRevision: 1,
        plannedContextRevision: 1,
      ));

      expect(decision.denialReason, CompanionPolicyDenialReason.capabilityNotFound);
    });

    test('mix creation and export remain non-executable', () {
      const gate = CompanionPolicyGate();
      for (final id in ['mix.create', 'mix.evolve_edit_rebuild', 'data.export']) {
        final decision = gate.evaluate(CompanionPolicyRequest(
          capabilityId: id,
          modelConsentGranted: true,
          allowedCapabilityIds: {id},
          modeAllowsInteraction: true,
          mode: CompanionExecutionMode.assist,
          userConfirmed: true,
          currentContextRevision: 1,
          plannedContextRevision: 1,
        ));
        expect(decision.allowed, isFalse, reason: id);
        expect(
          decision.denialReason,
          CompanionPolicyDenialReason.capabilityNotImplemented,
        );
      }
    });

    test('does not expose legacy local commands to the model automatically', () {
      const gate = CompanionPolicyGate();
      final decision = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'playback.play_top_recommendation',
        modelConsentGranted: true,
        allowedCapabilityIds: {'playback.play_top_recommendation'},
        modeAllowsInteraction: true,
        mode: CompanionExecutionMode.assist,
        userConfirmed: true,
        currentContextRevision: 1,
        plannedContextRevision: 1,
      ));

      expect(decision.allowed, isFalse);
      expect(
        decision.denialReason,
        CompanionPolicyDenialReason.capabilityNotModelCallable,
      );
    });

    test('requires explicit scope, mode permission, and fresh context', () {
      const gate = CompanionPolicyGate(capabilities: [executableCapability]);

      final outsideScope = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'test.reversible_action',
        modelConsentGranted: true,
        mode: CompanionExecutionMode.assist,
        modeAllowsInteraction: true,
        currentContextRevision: 2,
        plannedContextRevision: 2,
      ));
      expect(
        outsideScope.denialReason,
        CompanionPolicyDenialReason.capabilityOutsideUserScope,
      );

      final blockedMode = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'test.reversible_action',
        modelConsentGranted: true,
        allowedCapabilityIds: {'test.reversible_action'},
        mode: CompanionExecutionMode.assist,
        modeAllowsInteraction: false,
        currentContextRevision: 2,
        plannedContextRevision: 2,
      ));
      expect(
        blockedMode.denialReason,
        CompanionPolicyDenialReason.modeInteractionBlocked,
      );

      final stale = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'test.reversible_action',
        modelConsentGranted: true,
        allowedCapabilityIds: {'test.reversible_action'},
        mode: CompanionExecutionMode.assist,
        modeAllowsInteraction: true,
        currentContextRevision: 3,
        plannedContextRevision: 2,
      ));
      expect(stale.denialReason, CompanionPolicyDenialReason.staleContext);
    });

    test('suggest mode never executes and assist requires confirmation', () {
      const gate = CompanionPolicyGate(capabilities: [executableCapability]);

      final suggest = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'test.reversible_action',
        modelConsentGranted: true,
        allowedCapabilityIds: {'test.reversible_action'},
        mode: CompanionExecutionMode.suggest,
        modeAllowsInteraction: true,
        currentContextRevision: 1,
        plannedContextRevision: 1,
      ));
      expect(suggest.denialReason, CompanionPolicyDenialReason.suggestModeIsReadOnly);

      final unconfirmed = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'test.reversible_action',
        modelConsentGranted: true,
        allowedCapabilityIds: {'test.reversible_action'},
        mode: CompanionExecutionMode.assist,
        modeAllowsInteraction: true,
        currentContextRevision: 1,
        plannedContextRevision: 1,
      ));
      expect(
        unconfirmed.denialReason,
        CompanionPolicyDenialReason.confirmationRequired,
      );
    });

    test('autonomous execution is separately enabled and restricted to reversible no-confirm actions', () {
      const gate = CompanionPolicyGate(capabilities: [executableCapability]);
      final request = CompanionPolicyRequest(
        capabilityId: 'test.reversible_action',
        modelConsentGranted: true,
        allowedCapabilityIds: {'test.reversible_action'},
        mode: CompanionExecutionMode.autonomous,
        modeAllowsInteraction: true,
        currentContextRevision: 1,
        plannedContextRevision: 1,
        autonomousEnabled: false,
      );

      expect(
        gate.evaluate(request).denialReason,
        CompanionPolicyDenialReason.autonomousNotEnabled,
      );

      expect(
        gate.evaluate(CompanionPolicyRequest(
          capabilityId: 'test.reversible_action',
          modelConsentGranted: true,
          allowedCapabilityIds: {'test.reversible_action'},
          mode: CompanionExecutionMode.autonomous,
          modeAllowsInteraction: true,
          currentContextRevision: 1,
          plannedContextRevision: 1,
          autonomousEnabled: true,
        )).denialReason,
        CompanionPolicyDenialReason.autonomousRiskNotAllowed,
      );
    });

    test('allows autonomous mode only for explicitly enabled reversible no-confirm actions', () {
      const gate = CompanionPolicyGate(capabilities: [autonomousCapability]);
      final decision = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'test.autonomous_reversible_action',
        modelConsentGranted: true,
        allowedCapabilityIds: {'test.autonomous_reversible_action'},
        mode: CompanionExecutionMode.autonomous,
        modeAllowsInteraction: true,
        currentContextRevision: 7,
        plannedContextRevision: 7,
        autonomousEnabled: true,
      ));

      expect(decision.allowed, isTrue);
      expect(decision.capability, same(autonomousCapability));
    });

    test('allows an in-scope, fresh, confirmed assist request only when registered', () {
      const gate = CompanionPolicyGate(capabilities: [executableCapability]);
      final decision = gate.evaluate(const CompanionPolicyRequest(
        capabilityId: 'test.reversible_action',
        modelConsentGranted: true,
        allowedCapabilityIds: {'test.reversible_action'},
        mode: CompanionExecutionMode.assist,
        modeAllowsInteraction: true,
        currentContextRevision: 4,
        plannedContextRevision: 4,
        userConfirmed: true,
      ));

      expect(decision.allowed, isTrue);
      expect(decision.capability, same(executableCapability));
    });
  });
}
