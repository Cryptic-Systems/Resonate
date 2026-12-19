import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/models/dj_sfx_asset_catalog.dart';

Map<String, Object?> asset({
  String id = 'whooshes-whoosh-medium-hard-0123456789',
  String path = 'assets/sfx/catalog/whooshes/whooshes-whoosh-medium-hard-0123456789.wav',
  String usage = 'dj',
}) => {
  'id': id, 'name': 'Whoosh Medium Hard', 'category': 'whooshes',
  'usage': usage, 'path': path, 'sha256': 'a' * 64,
  'sizeBytes': 120000, 'durationSeconds': 1.25,
  'sampleRate': 48000, 'channels': 2, 'bitsPerSample': 24,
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
          path: 'assets/sfx/catalog/interface/interface-click-button-soft-012345678a.wav',
          usage: 'ui'),
        asset(id: 'logo-stings-sting-airy-short-012345678b',
          path: 'assets/sfx/catalog/logo-stings/logo-stings-sting-airy-short-012345678b.wav',
          usage: 'branding'),
      ]));
      expect(catalog.assets, hasLength(3));
      expect(catalog.mixEffects, hasLength(1));
      expect(catalog.interfaceSounds, hasLength(1));
      expect(catalog.brandingSounds, hasLength(1));
      expect(catalog.byId(catalog.assets.first.id)?.durationMs, 1250);
    });

    test('rejects duplicate IDs and duplicate asset paths', () {
      expect(() => DjSfxAssetCatalog.fromJson(manifest([
        asset(), asset(path: 'assets/sfx/catalog/whooshes/other.wav'),
      ])), throwsFormatException);
      expect(() => DjSfxAssetCatalog.fromJson(manifest([
        asset(), asset(id: 'other-valid-stable-id-012345678a'),
      ])), throwsFormatException);
    });


    test('rejects duplicate content hashes even when IDs and paths differ', () {
      final first = asset();
      final second = asset(
        id: 'another-valid-sfx-id-0123456789',
        path: 'assets/sfx/catalog/whooshes/another-valid-sfx-id-0123456789.wav',
      );
      expect(
        () => DjSfxAssetCatalog.fromJson(manifest([first, second])),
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
