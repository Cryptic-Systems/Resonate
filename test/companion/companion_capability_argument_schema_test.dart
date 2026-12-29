import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/companion_capability_argument_schema.dart';

void main() {
  const validator = CompanionModelProposalValidator();

  group('CompanionCapabilityArgumentSchemas', () {
    test('schema inventory references only registered capabilities', () {
      expect(companionSchemasReferenceKnownCapabilities(), isTrue);
    });

    test('no-argument actions reject unknown fields', () {
      expect(
        CompanionCapabilityArgumentSchemas.validate(
          'companion.explain_session',
          {'trackId': 'untrusted'},
        ),
        isNotNull,
      );
      expect(
        CompanionCapabilityArgumentSchemas.validate(
          'companion.explain_session',
          const <String, Object?>{},
        ),
        isNull,
      );
    });

    test('exploration direction is a required closed enum', () {
      expect(
        CompanionCapabilityArgumentSchemas.validate(
          'intelligence.adjust_exploration',
          {'direction': 'increase'},
        ),
        isNull,
      );
      expect(
        CompanionCapabilityArgumentSchemas.validate(
          'intelligence.adjust_exploration',
          {'direction': 'decrease'},
        ),
        isNull,
      );
      expect(
        CompanionCapabilityArgumentSchemas.validate(
          'intelligence.adjust_exploration',
          {'direction': 'reset'},
        ),
        isNotNull,
      );
      expect(
        CompanionCapabilityArgumentSchemas.validate(
          'intelligence.adjust_exploration',
          const <String, Object?>{},
        ),
        isNotNull,
      );
    });

    test('proposal validator enforces request scope and context freshness', () {
      final outOfScope = validator.validate(
        capabilityId: 'companion.explain_session',
        arguments: const {},
        proposalContextRevision: 5,
        currentContextRevision: 5,
        requestCapabilityScope: const {},
      );
      expect(outOfScope.valid, isFalse);
      expect(outOfScope.denialReason,
          CompanionProposalDenialReason.capabilityNotInRequestScope);

      final stale = validator.validate(
        capabilityId: 'companion.explain_session',
        arguments: const {},
        proposalContextRevision: 4,
        currentContextRevision: 5,
        requestCapabilityScope: const {'companion.explain_session'},
      );
      expect(stale.valid, isFalse);
      expect(stale.denialReason, CompanionProposalDenialReason.staleContext);
    });

    test('proposal validator accepts only a scoped, fresh, schema-valid proposal', () {
      final result = validator.validate(
        capabilityId: 'intelligence.adjust_exploration',
        arguments: const {'direction': 'increase'},
        proposalContextRevision: 8,
        currentContextRevision: 8,
        requestCapabilityScope: const {'intelligence.adjust_exploration'},
      );
      expect(result.valid, isTrue);
      expect(result.denialReason, isNull);
    });

    test('unregistered and excluded capabilities cannot acquire schemas', () {
      expect(
        CompanionCapabilityArgumentSchemas.validate('mix.create', const {}),
        isNotNull,
      );
      expect(
        CompanionCapabilityArgumentSchemas.validate('data.export', const {}),
        isNotNull,
      );
      expect(
        CompanionCapabilityArgumentSchemas.validate('unknown.operation', const {}),
        isNotNull,
      );
    });
  });
}
