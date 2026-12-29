import 'dart:convert';

import 'companion_capability_registry.dart';
import 'companion_capability_argument_schema.dart';

/// Provider-neutral request contract. Implementations must not persist prompts
/// or send context to a remote service without the separate consent/data-flow
/// contract being approved by the application.
class CompanionModelRequest {
  final String userMessage;
  final int contextRevision;
  final Map<String, Object?> contextPayload;
  final Set<String> allowedCapabilityIds;

  CompanionModelRequest({
    required this.userMessage,
    required this.contextRevision,
    Map<String, Object?> contextPayload = const <String, Object?>{},
    Set<String> allowedCapabilityIds = const <String>{},
  })  : contextPayload = _freezeContext(contextPayload),
        allowedCapabilityIds = Set<String>.unmodifiable(allowedCapabilityIds) {
    if (userMessage.trim().isEmpty || userMessage.length > 4000) {
      throw ArgumentError.value(userMessage, 'userMessage', 'Must contain 1–4000 characters.');
    }
    if (contextRevision < 0) {
      throw ArgumentError.value(contextRevision, 'contextRevision', 'Must be non-negative.');
    }
  }

  static Map<String, Object?> _freezeContext(Map<String, Object?> source) {
    return Map<String, Object?>.unmodifiable({
      for (final entry in source.entries)
        entry.key: _freezeContextValue(entry.value),
    });
  }

  static Object? _freezeContextValue(Object? value) {
    if (value == null || value is String || value is bool || value is int) {
      return value;
    }
    if (value is double) {
      if (!value.isFinite) {
        throw ArgumentError.value(value, 'contextPayload', 'Numbers must be finite.');
      }
      return value;
    }
    if (value is List) {
      return List<Object?>.unmodifiable(value.map(_freezeContextValue));
    }
    if (value is Map) {
      final copy = <String, Object?>{};
      for (final entry in value.entries) {
        if (entry.key is! String) {
          throw ArgumentError.value(value, 'contextPayload', 'Map keys must be strings.');
        }
        copy[entry.key as String] = _freezeContextValue(entry.value);
      }
      return Map<String, Object?>.unmodifiable(copy);
    }
    throw ArgumentError.value(value, 'contextPayload', 'Contains a non-JSON value.');
  }
}

/// Adapter boundary only. No local/cloud provider is selected or implemented
/// here; provider-specific consent, retention, authentication, and transport
/// must be reviewed before an implementation is added.
abstract interface class CompanionModelAdapter {
  String get providerId;

  Future<String> generate(CompanionModelRequest request);
}

class CompanionModelActionProposal {
  final String capabilityId;
  final Map<String, Object?> arguments;
  final int contextRevision;

  CompanionModelActionProposal._({
    required this.capabilityId,
    required Map<String, Object?> arguments,
    required this.contextRevision,
  }) : arguments = Map.unmodifiable(arguments);
}

class CompanionModelResponse {
  final String message;
  final String? clarificationQuestion;
  final CompanionModelActionProposal? actionProposal;

  const CompanionModelResponse({
    required this.message,
    this.clarificationQuestion,
    this.actionProposal,
  });
}

/// Strict decoder for the model's JSON envelope.
///
/// Decoding creates an untrusted proposal only. It never calls a capability,
/// policy gate, provider, Psychic bridge, or native method channel.
class CompanionModelResponseDecoder {
  static const int maxResponseCharacters = 16000;
  static const int maxArgumentDepth = 6;
  static const int maxArgumentNodes = 64;

  final List<CompanionCapability> capabilities;

  const CompanionModelResponseDecoder({
    this.capabilities = CompanionCapabilityRegistry.all,
  });

  CompanionModelResponse decode(String raw) {
    if (raw.length > maxResponseCharacters) {
      throw const FormatException('Companion response exceeds the size limit.');
    }

    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Companion response must be a JSON object.');
    }
    _requireKeys(
      decoded,
      const {'message', 'clarificationQuestion', 'action'},
      'response',
    );

    final message = decoded['message'];
    if (message is! String || message.trim().isEmpty || message.length > 4000) {
      throw const FormatException('Response message must contain 1–4000 characters.');
    }

    final questionValue = decoded['clarificationQuestion'];
    String? question;
    if (questionValue != null) {
      if (questionValue is! String ||
          questionValue.trim().isEmpty ||
          questionValue.length > 1000) {
        throw const FormatException('Clarification question is invalid.');
      }
      question = questionValue.trim();
    }

    final actionValue = decoded['action'];
    CompanionModelActionProposal? proposal;
    if (actionValue != null) {
      if (question != null) {
        throw const FormatException('A response cannot ask a question and propose an action together.');
      }
      if (actionValue is! Map<String, dynamic>) {
        throw const FormatException('Action proposal must be a JSON object.');
      }
      _requireKeys(
        actionValue,
        const {'capabilityId', 'arguments', 'contextRevision'},
        'action',
      );

      final capabilityId = actionValue['capabilityId'];
      final arguments = actionValue['arguments'];
      final revision = actionValue['contextRevision'];
      if (capabilityId is! String || capabilityId.trim().isEmpty) {
        throw const FormatException('Action capability ID is invalid.');
      }
      if (arguments is! Map<String, dynamic>) {
        throw const FormatException('Action arguments must be a JSON object.');
      }
      if (revision is! int || revision < 0) {
        throw const FormatException('Action context revision is invalid.');
      }

      CompanionCapability? capability;
      for (final candidate in capabilities) {
        if (candidate.id == capabilityId) {
          capability = candidate;
          break;
        }
      }
      if (capability == null ||
          capability.status == CompanionCapabilityStatus.excluded ||
          capability.status == CompanionCapabilityStatus.unsupported) {
        throw const FormatException('Action references an unknown or excluded capability.');
      }

      var nodes = 0;
      _validateJsonValue(arguments, depth: 0, nodes: () => ++nodes);
      if (nodes > maxArgumentNodes) {
        throw const FormatException('Action arguments exceed the complexity limit.');
      }
      final schemaError = CompanionCapabilityArgumentSchemas.validate(
        capabilityId,
        arguments,
      );
      if (schemaError != null) {
        throw FormatException('Invalid action arguments: $schemaError');
      }
      proposal = CompanionModelActionProposal._(
        capabilityId: capabilityId,
        arguments: _copyJsonMap(arguments),
        contextRevision: revision,
      );
    }

    return CompanionModelResponse(
      message: message.trim(),
      clarificationQuestion: question,
      actionProposal: proposal,
    );
  }

  static void _requireKeys(
    Map<String, dynamic> value,
    Set<String> allowed,
    String label,
  ) {
    for (final key in value.keys) {
      if (!allowed.contains(key)) {
        throw FormatException('Unexpected $label field: $key');
      }
    }
  }

  static void _validateJsonValue(
    Object? value, {
    required int depth,
    required int Function() nodes,
  }) {
    if (depth > maxArgumentDepth || nodes() > maxArgumentNodes) {
      throw const FormatException('Action arguments exceed the complexity limit.');
    }
    if (value == null || value is bool || value is int) return;
    if (value is double) {
      if (!value.isFinite) {
        throw const FormatException('Action arguments contain a non-finite number.');
      }
      return;
    }
    if (value is String) {
      if (value.length > 1000) {
        throw const FormatException('Action argument text exceeds the size limit.');
      }
      return;
    }
    if (value is List) {
      for (final item in value) {
        _validateJsonValue(item, depth: depth + 1, nodes: nodes);
      }
      return;
    }
    if (value is Map) {
      for (final entry in value.entries) {
        if (entry.key is! String || (entry.key as String).length > 80) {
          throw const FormatException('Action argument key is invalid.');
        }
        _validateJsonValue(entry.value, depth: depth + 1, nodes: nodes);
      }
      return;
    }
    throw const FormatException('Action arguments contain an unsupported value.');
  }

  static Map<String, Object?> _copyJsonMap(Map<String, dynamic> source) {
    return Map<String, Object?>.unmodifiable({
      for (final entry in source.entries)
        entry.key: _copyJsonValue(entry.value),
    });
  }

  static Object? _copyJsonValue(Object? value) {
    if (value is Map) {
      return Map<String, Object?>.unmodifiable({
        for (final entry in value.entries)
          entry.key as String: _copyJsonValue(entry.value),
      });
    }
    if (value is List) {
      return List<Object?>.unmodifiable(value.map(_copyJsonValue));
    }
    return value;
  }
}
