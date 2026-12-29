import 'companion_capability_registry.dart';

enum CompanionArgumentType {
  boolean,
  integer,
  number,
  string,
  stringEnum,
}

/// A deliberately small JSON argument contract. Capability-specific schemas
/// are reviewed in source; model output cannot define or widen these schemas.
class CompanionArgumentField {
  final String name;
  final CompanionArgumentType type;
  final bool required;
  final num? minimum;
  final num? maximum;
  final int maxLength;
  final Set<String> allowedValues;

  const CompanionArgumentField({
    required this.name,
    required this.type,
    this.required = true,
    this.minimum,
    this.maximum,
    this.maxLength = 256,
    this.allowedValues = const <String>{},
  });
}

class CompanionCapabilityArgumentSchema {
  final String capabilityId;
  final List<CompanionArgumentField> fields;

  const CompanionCapabilityArgumentSchema({
    required this.capabilityId,
    this.fields = const <CompanionArgumentField>[],
  });

  String? validate(Map<String, Object?> arguments) {
    final byName = <String, CompanionArgumentField>{
      for (final field in fields) field.name: field,
    };
    for (final key in arguments.keys) {
      if (!byName.containsKey(key)) return 'Unexpected argument: $key';
    }
    for (final field in fields) {
      final value = arguments[field.name];
      if (value == null) {
        if (field.required) return 'Missing required argument: ${field.name}';
        continue;
      }
      switch (field.type) {
        case CompanionArgumentType.boolean:
          if (value is! bool) return '${field.name} must be a boolean.';
        case CompanionArgumentType.integer:
          if (value is! int) return '${field.name} must be an integer.';
          if (field.minimum != null && value < field.minimum!) {
            return '${field.name} is below its minimum.';
          }
          if (field.maximum != null && value > field.maximum!) {
            return '${field.name} is above its maximum.';
          }
        case CompanionArgumentType.number:
          if (value is! num || !value.isFinite) {
            return '${field.name} must be a finite number.';
          }
          if (field.minimum != null && value < field.minimum!) {
            return '${field.name} is below its minimum.';
          }
          if (field.maximum != null && value > field.maximum!) {
            return '${field.name} is above its maximum.';
          }
        case CompanionArgumentType.string:
          if (value is! String || value.trim().isEmpty ||
              value.length > field.maxLength) {
            return '${field.name} must be a non-empty string of at most ${field.maxLength} characters.';
          }
        case CompanionArgumentType.stringEnum:
          if (value is! String || !field.allowedValues.contains(value)) {
            return '${field.name} must be one of: ${field.allowedValues.join(', ')}.';
          }
      }
    }
    return null;
  }
}

class CompanionCapabilityArgumentSchemas {
  CompanionCapabilityArgumentSchemas._();

  /// Only operations already present in the deterministic Companion command
  /// executor have schemas here. This does not make them model-callable.
  static const List<CompanionCapabilityArgumentSchema> all = [
    CompanionCapabilityArgumentSchema(
      capabilityId: 'companion.explain_session',
    ),
    CompanionCapabilityArgumentSchema(
      capabilityId: 'playback.play_similar_tracks',
    ),
    CompanionCapabilityArgumentSchema(
      capabilityId: 'intelligence.adjust_exploration',
      fields: [
        CompanionArgumentField(
          name: 'direction',
          type: CompanionArgumentType.stringEnum,
          allowedValues: {'increase', 'decrease'},
        ),
      ],
    ),
    CompanionCapabilityArgumentSchema(
      capabilityId: 'intelligence.avoid_current_artist',
    ),
    CompanionCapabilityArgumentSchema(
      capabilityId: 'playback.play_top_recommendation',
    ),
  ];

  static CompanionCapabilityArgumentSchema? byCapabilityId(String id) {
    for (final schema in all) {
      if (schema.capabilityId == id) return schema;
    }
    return null;
  }

  static String? validate(String capabilityId, Map<String, Object?> arguments) {
    final schema = byCapabilityId(capabilityId);
    if (schema == null) return 'Capability has no reviewed argument schema.';
    return schema.validate(arguments);
  }
}

enum CompanionProposalDenialReason {
  capabilityNotInRequestScope,
  staleContext,
  schemaUnavailable,
  invalidArguments,
}

class CompanionProposalValidation {
  final bool valid;
  final CompanionProposalDenialReason? denialReason;
  final String? detail;

  const CompanionProposalValidation._(this.valid, this.denialReason, this.detail);

  const CompanionProposalValidation.accepted()
      : this._(true, null, null);

  const CompanionProposalValidation.rejected(
    CompanionProposalDenialReason reason,
    String detail,
  ) : this._(false, reason, detail);
}

/// Validates an untrusted decoded proposal against the request that produced
/// it. Authorization and execution remain separate responsibilities.
class CompanionModelProposalValidator {
  const CompanionModelProposalValidator();

  CompanionProposalValidation validate({
    required String capabilityId,
    required Map<String, Object?> arguments,
    required int proposalContextRevision,
    required int currentContextRevision,
    required Set<String> requestCapabilityScope,
  }) {
    if (!requestCapabilityScope.contains(capabilityId)) {
      return const CompanionProposalValidation.rejected(
        CompanionProposalDenialReason.capabilityNotInRequestScope,
        'Capability was not included in this request scope.',
      );
    }
    if (proposalContextRevision != currentContextRevision) {
      return const CompanionProposalValidation.rejected(
        CompanionProposalDenialReason.staleContext,
        'The app context changed after this proposal was prepared.',
      );
    }
    final schema = CompanionCapabilityArgumentSchemas.byCapabilityId(capabilityId);
    if (schema == null) {
      return const CompanionProposalValidation.rejected(
        CompanionProposalDenialReason.schemaUnavailable,
        'No reviewed argument schema exists for this capability.',
      );
    }
    final error = schema.validate(arguments);
    if (error != null) {
      return CompanionProposalValidation.rejected(
        CompanionProposalDenialReason.invalidArguments,
        error,
      );
    }
    return const CompanionProposalValidation.accepted();
  }
}

/// Ensures schema inventory does not silently drift away from known registry
/// entries. Excluded and planned capabilities intentionally have no schema.
bool companionSchemasReferenceKnownCapabilities() {
  return CompanionCapabilityArgumentSchemas.all.every(
    (schema) => CompanionCapabilityRegistry.byId(schema.capabilityId) != null,
  );
}
