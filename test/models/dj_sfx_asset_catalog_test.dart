import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/dj_sfx_asset_catalog.dart';

Map<String, Object?> asset({
  String id = 'whooshes-whoosh-medium-hard-0123456789',
  String? path,
  String category = 'whooshes',
  String usage = 'dj',
  String sha256 = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  int sizeBytes = 120000,
}) => {
  'id': id,
  'name': 'Whoosh Medium Hard',
  'category': category,
  'usage': usage,
  'path': path ?? 'assets/sfx/catalog/$category/$id.wav',
  'sha256': sha256,
  'sizeBytes': sizeBytes,
  'durationSeconds': 1.25,
  'sampleRate': 48000,
  'channels': 2,
  'bitsPerSample': 24,
};

String manifest(List<Map<String, Object?>> assets) => jsonEncode({
  'schemaVersion': 1, 'assetCount': assets.length, 'assets': assets,
});

void main() {
  group('DjSfxAssetCatalog', () {
    test('parses stable asset identity and separates DJ, UI and branding usage', () {
      final catalog = DjSfxAssetCatalog.fromJson(manifest([
        asset(),
        asset(id: 'interface-click-button-soft-012345678a',
          category: 'interface', usage: 'ui', sha256: 'b' * 64),
        asset(id: 'logo-stings-sting-airy-short-012345678b',
          category: 'logo-stings', usage: 'branding', sha256: 'c' * 64),
      ]));
      expect(catalog.assets, hasLength(3));
      expect(catalog.mixEffects, hasLength(1));
      expect(catalog.interfaceSounds, hasLength(1));
      expect(catalog.brandingSounds, hasLength(1));
      expect(catalog.byId(catalog.assets.first.id)?.durationMs, 1250);
    });

    test('verifies exact asset bytes against the manifest SHA-256 and size', () async {
      final bytes = Uint8List(120000);
      final digest = await Sha256().hash(bytes);
      final expectedHash = digest.bytes
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      final sfx = DjSfxAsset.fromJson(asset(sha256: expectedHash));
      expect(await sfx.verifyBytes(bytes), bytes);

      final tampered = Uint8List.fromList(bytes)..[bytes.length - 1] = 1;
      await expectLater(sfx.verifyBytes(tampered), throwsFormatException);
      await expectLater(
        sfx.verifyBytes(Uint8List(119999)),
        throwsFormatException,
      );
    });

    test('rejects duplicate stable asset IDs', () {
      expect(
        () => DjSfxAssetCatalog.fromJson(manifest([asset(), asset()])),
        throwsFormatException,
      );
    });

    test('rejects duplicate content hashes even when IDs and paths differ', () {
      final first = asset();
      final second = asset(
        id: 'whooshes-another-valid-sfx-id-0123456789',
      );
      expect(
        () => DjSfxAssetCatalog.fromJson(manifest([first, second])),
        throwsFormatException,
      );
    });

    test('rejects a category that does not match its asset path and ID', () {
      expect(
        () => DjSfxAssetCatalog.fromJson(manifest([
          asset(category: 'impacts'),
        ])),
        throwsFormatException,
      );
    });

    test('rejects paths outside the catalogue and traversal paths', () {
      for (final path in [
        'assets/sfx/whoosh.wav',
        'assets/sfx/catalog/../../outside.wav',
        'https://example.com/effect.wav',
      ]) {
        expect(() => DjSfxAssetCatalog.fromJson(manifest([asset(path: path)])),
          throwsFormatException);
      }
    });

    test('rejects unsupported encoding, sample rate, channel count and oversized assets', () {
      for (final invalid in [
        {...asset(), 'sampleRate': 44100},
        {...asset(), 'channels': 4},
        {...asset(), 'bitsPerSample': 16},
        {...asset(), 'sizeBytes': 9 * 1024 * 1024},
        {...asset(), 'durationSeconds': 11},
        {...asset(), 'usage': 'unknown'},
      ]) {
        expect(() => DjSfxAssetCatalog.fromJson(manifest([invalid])),
          throwsFormatException);
      }
    });

    test('requires manifest count and schema to match', () {
      expect(() => DjSfxAssetCatalog.fromJson(jsonEncode({
        'schemaVersion': 1, 'assetCount': 2, 'assets': [asset()],
      })), throwsFormatException);
      expect(() => DjSfxAssetCatalog.fromJson(jsonEncode({
        'schemaVersion': 2, 'assetCount': 0, 'assets': [],
      })), throwsFormatException);
    });
  });
}
