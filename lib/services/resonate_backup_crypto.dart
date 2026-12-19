import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Portable authenticated encryption for Resonate recovery payloads.
///
/// The passphrase is used only to derive an in-memory key. Neither the
/// passphrase nor the derived key is serialized into the backup.
class ResonateBackupCrypto {
  ResonateBackupCrypto._();

  static const int formatVersion = 1;
  static const int pbkdf2Iterations = 600000;
  static const int saltLength = 16;

  static final AesGcm _cipher = AesGcm.with256bits();
  static final Pbkdf2 _kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: pbkdf2Iterations,
    bits: 256,
  );

  /// Encrypts one payload into a self-describing JSON envelope.
  ///
  /// [context] is authenticated as additional data so an encrypted file
  /// cannot be substituted for a different logical file in a snapshot.
  static Future<Map<String, Object>> encrypt(
    List<int> plaintext, {
    required String passphrase,
    required String context,
  }) async {
    _validatePassphrase(passphrase);
    if (context.isEmpty) {
      throw ArgumentError.value(context, 'context', 'Must not be empty.');
    }

    final salt = _secureRandomBytes(saltLength);
    final key = await _deriveKey(passphrase, salt);
    final box = await _cipher.encrypt(
      plaintext,
      secretKey: key,
      aad: _associatedData(context),
    );

    return <String, Object>{
      'format': 'resonate_encrypted_payload',
      'version': formatVersion,
      'algorithm': 'AES-256-GCM',
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': pbkdf2Iterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
      'ciphertext': base64Encode(box.cipherText),
    };
  }

  /// Authenticates and decrypts a payload. A wrong passphrase, altered
  /// ciphertext, nonce, tag, or context fails closed.
  static Future<List<int>> decrypt(
    Map<String, dynamic> envelope, {
    required String passphrase,
    required String context,
  }) async {
    _validatePassphrase(passphrase);
    if (context.isEmpty) {
      throw ArgumentError.value(context, 'context', 'Must not be empty.');
    }
    if (envelope['format'] != 'resonate_encrypted_payload' ||
        envelope['version'] != formatVersion ||
        envelope['algorithm'] != 'AES-256-GCM' ||
        envelope['kdf'] != 'PBKDF2-HMAC-SHA256' ||
        envelope['iterations'] != pbkdf2Iterations) {
      throw const FormatException('Unsupported encrypted backup payload format.');
    }

    try {
      final salt = base64Decode(envelope['salt'] as String);
      final nonce = base64Decode(envelope['nonce'] as String);
      final mac = base64Decode(envelope['mac'] as String);
      final ciphertext = base64Decode(envelope['ciphertext'] as String);
      if (salt.length != saltLength || nonce.length != 12 || mac.length != 16) {
        throw const FormatException('Encrypted backup metadata has invalid lengths.');
      }
      final key = await _deriveKey(passphrase, salt);
      return await _cipher.decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
        aad: _associatedData(context),
      );
    } on SecretBoxAuthenticationError {
      rethrow;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(
        'Could not authenticate this backup. Check the recovery passphrase or file integrity.',
      );
    }
  }

  static Future<SecretKey> _deriveKey(String passphrase, List<int> salt) {
    return _kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
  }

  static List<int> _associatedData(String context) =>
      utf8.encode('resonate-recovery-v$formatVersion:$context');

  static List<int> _secureRandomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256), growable: false);
  }

  static void _validatePassphrase(String passphrase) {
    if (passphrase.trim().length < 12) {
      throw ArgumentError.value(
        passphrase,
        'passphrase',
        'Use a recovery passphrase of at least 12 characters.',
      );
    }
  }
}
