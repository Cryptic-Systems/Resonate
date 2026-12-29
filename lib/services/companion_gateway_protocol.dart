import 'dart:convert';

import 'companion_model_contract.dart';

enum CompanionGatewayErrorCode {
  invalidRequest,
  unauthorized,
  forbidden,
  rateLimited,
  providerUnavailable,
  gatewayUnavailable,
  requestTimeout,
  responseInvalid,
  serviceDisabled,
}

class CompanionGatewaySuccess {
  final String requestId;
  final String message;
  final String? clarificationQuestion;

  const CompanionGatewaySuccess({
    required this.requestId,
    required this.message,
    this.clarificationQuestion,
  });
}

class CompanionGatewayFailure {
  final String requestId;
  final CompanionGatewayErrorCode code;
  final String safeMessage;

  const CompanionGatewayFailure({
    required this.requestId,
    required this.code,
    required this.safeMessage,
  });
}

/// Pure JSON protocol codec for the proposed Companion gateway contract.
///
/// This class intentionally has no transport, URL, credential, retry, storage,
/// provider, or app-action behavior. It can be tested without enabling network
/// access in the Android application.
class CompanionGatewayProtocol {
  static const int contractVersion = 1;
  static const int maxResponseCharacters = 16000;
  static const int maxRequestIdCharacters = 128;
  static const int maxLocaleCharacters = 35;

  static const Map<String, CompanionGatewayErrorCode> _errorCodes = {
    'invalid_request': CompanionGatewayErrorCode.invalidRequest,
    'unauthorized': CompanionGatewayErrorCode.unauthorized,
    'forbidden': CompanionGatewayErrorCode.forbidden,
    'rate_limited': CompanionGatewayErrorCode.rateLimited,
    'provider_unavailable': CompanionGatewayErrorCode.providerUnavailable,
    'gateway_unavailable': CompanionGatewayErrorCode.gatewayUnavailable,
    'request_timeout': CompanionGatewayErrorCode.requestTimeout,
    'response_invalid': CompanionGatewayErrorCode.responseInvalid,
    'service_disabled': CompanionGatewayErrorCode.serviceDisabled,
  };

  /// Encodes a v1 request. Any action scope is rejected rather than ignored.
  static String encodeRequest({
    required CompanionModelRequest request,
    required String requestId,
    String locale = 'en',
  }) {
    _validateRequestId(requestId);
    _validateLocale(locale);
    if (request.allowedCapabilityIds.isNotEmpty) {
      throw ArgumentError.value(
        request.allowedCapabilityIds,
        'allowedCapabilityIds',
        'The gateway v1 contract is text-only and accepts no capabilities.',
      );
    }

    final envelope = <String, Object?>{
      'contractVersion': contractVersion,
      'requestId': requestId,
      'message': request.userMessage,
      'locale': locale,
      'contextRevision': request.contextRevision,
    };
    if (request.contextPayload.isNotEmpty) {
      envelope['context'] = request.contextPayload;
    }
    return jsonEncode(envelope);
  }

  /// Decodes only the exact v1 text-only success envelope.
  static CompanionGatewaySuccess decodeSuccess(
    String raw, {
    required String expectedRequestId,
  }) {
    _validateRequestId(expectedRequestId);
    final decoded = _decodeObject(raw);
    _requireExactKeys(
      decoded,
      const {
        'contractVersion',
        'requestId',
        'message',
        'clarificationQuestion',
      },
      'success',
    );
    _validateVersion(decoded['contractVersion']);
    _validateResponseRequestId(decoded['requestId'], expectedRequestId);

    final message = decoded['message'];
    if (message is! String || message.trim().isEmpty || message.length > 4000) {
      throw const FormatException('Gateway message is invalid.');
    }

    final questionValue = decoded['clarificationQuestion'];
    String? question;
    if (questionValue != null) {
      if (questionValue is! String ||
          questionValue.trim().isEmpty ||
          questionValue.length > 1000) {
        throw const FormatException('Gateway clarification question is invalid.');
      }
      question = questionValue.trim();
    }

    return CompanionGatewaySuccess(
      requestId: expectedRequestId,
      message: message.trim(),
      clarificationQuestion: question,
    );
  }

  /// Decodes a stable error envelope without exposing provider internals.
  static CompanionGatewayFailure decodeFailure(
    String raw, {
    required String expectedRequestId,
  }) {
    _validateRequestId(expectedRequestId);
    final decoded = _decodeObject(raw);
    _requireExactKeys(
      decoded,
      const {'contractVersion', 'requestId', 'error'},
      'failure',
    );
    _validateVersion(decoded['contractVersion']);
    _validateResponseRequestId(decoded['requestId'], expectedRequestId);

    final error = decoded['error'];
    if (error is! Map<String, dynamic>) {
      throw const FormatException('Gateway error object is invalid.');
    }
    _requireExactKeys(error, const {'code', 'message'}, 'error');
    final codeValue = error['code'];
    final messageValue = error['message'];
    if (codeValue is! String || !_errorCodes.containsKey(codeValue)) {
      throw const FormatException('Gateway error code is unknown.');
    }
    if (messageValue is! String ||
        messageValue.trim().isEmpty ||
        messageValue.length > 500) {
      throw const FormatException('Gateway error message is invalid.');
    }

    return CompanionGatewayFailure(
      requestId: expectedRequestId,
      code: _errorCodes[codeValue]!,
      safeMessage: messageValue.trim(),
    );
  }

  static Map<String, dynamic> _decodeObject(String raw) {
    if (raw.length > maxResponseCharacters) {
      throw const FormatException('Gateway response exceeds the size limit.');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Gateway response must be a JSON object.');
    }
    return decoded;
  }

  static void _validateVersion(Object? value) {
    if (value != contractVersion) {
      throw const FormatException('Unsupported gateway contract version.');
    }
  }

  static void _validateResponseRequestId(
    Object? value,
    String expectedRequestId,
  ) {
    if (value is! String || value != expectedRequestId) {
      throw const FormatException('Gateway response request ID mismatch.');
    }
  }

  static void _validateRequestId(String value) {
    if (value.isEmpty ||
        value.length > maxRequestIdCharacters ||
        !RegExp(r'^[A-Za-z0-9._~-]+$').hasMatch(value)) {
      throw ArgumentError.value(value, 'requestId', 'Request ID is invalid.');
    }
  }

  static void _validateLocale(String value) {
    if (value.isEmpty ||
        value.length > maxLocaleCharacters ||
        !RegExp(r'^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$').hasMatch(value)) {
      throw ArgumentError.value(value, 'locale', 'Locale tag is invalid.');
    }
  }

  static void _requireExactKeys(
    Map<String, dynamic> value,
    Set<String> expected,
    String label,
  ) {
    if (value.length != expected.length ||
        !value.keys.every(expected.contains)) {
      throw FormatException('Gateway $label envelope has unexpected fields.');
    }
  }
}
