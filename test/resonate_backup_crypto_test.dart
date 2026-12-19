import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/resonate_backup_crypto.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('encrypted payload round-trips and uses fresh salt and nonce', () async {
    const passphrase = 'correct horse battery staple';
    final plaintext = utf8.encode('Resonate recovery payload');
    final first = await ResonateBackupCrypto.encrypt(
      plaintext,
      passphrase: passphrase,
      context: 'Settings/general_settings.json',
    );
    final second = await ResonateBackupCrypto.encrypt(
      plaintext,
      passphrase: passphrase,
      context: 'Settings/general_settings.json',
    );

    expect(
      await ResonateBackupCrypto.decrypt(
        first,
        passphrase: passphrase,
        context: 'Settings/general_settings.json',
      ),
      plaintext,
    );
    expect(first['salt'], isNot(second['salt']));
    expect(first['nonce'], isNot(second['nonce']));
    expect(first, isNot(contains('passphrase')));
    expect(first, isNot(contains('key')));
  });

  test('wrong passphrase and changed context cannot decrypt a payload', () async {
    final envelope = await ResonateBackupCrypto.encrypt(
      utf8.encode('private settings'),
      passphrase: 'correct horse battery staple',
      context: 'Settings/general_settings.json',
    );

    await expectLater(
      ResonateBackupCrypto.decrypt(
        envelope,
        passphrase: 'incorrect horse battery staple',
        context: 'Settings/general_settings.json',
      ),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
    await expectLater(
      ResonateBackupCrypto.decrypt(
        envelope,
        passphrase: 'correct horse battery staple',
        context: 'Equalizer/equalizer.json',
      ),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('tampered ciphertext and truncated metadata are rejected', () async {
    final envelope = await ResonateBackupCrypto.encrypt(
      utf8.encode('private settings'),
      passphrase: 'correct horse battery staple',
      context: 'Settings/general_settings.json',
    );
    final tampered = Map<String, dynamic>.from(envelope);
    final bytes = base64Decode(tampered['ciphertext'] as String);
    bytes[0] ^= 1;
    tampered['ciphertext'] = base64Encode(bytes);

    await expectLater(
      ResonateBackupCrypto.decrypt(
        tampered,
        passphrase: 'correct horse battery staple',
        context: 'Settings/general_settings.json',
      ),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );

    final malformed = Map<String, dynamic>.from(envelope)..['salt'] = 'AA==';
    await expectLater(
      ResonateBackupCrypto.decrypt(
        malformed,
        passphrase: 'correct horse battery staple',
        context: 'Settings/general_settings.json',
      ),
      throwsFormatException,
    );
  });

  test('short recovery passphrases are rejected', () async {
    await expectLater(
      ResonateBackupCrypto.encrypt(
        utf8.encode('payload'),
        passphrase: 'too-short',
        context: 'manifest.json',
      ),
      throwsArgumentError,
    );
  });
}
