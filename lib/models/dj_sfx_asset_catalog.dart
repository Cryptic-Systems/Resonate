import 'dart:convert';

import 'package:flutter/services.dart';

/// One immutable, content-addressed sound effect in Resonate's bundled library.
class DjSfxAsset {
  const DjSfxAsset({
    required this.id,
    required this.name,
    required this.category,
    required this.usage,
    required this.path,
    required this.sha256,
    required this.sizeBytes,
    required this.durationMs,
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
  });

  final String id;
  final String name;
  final String category;

  /// dj, ui, or branding. UI/branding sounds are not offered as mix cues.
  final String usage;
  final String path;
  final String sha256;
  final int sizeBytes;
  final int durationMs;
  final int sampleRate;
  final int channels;
  final int bitsPerSample;

  bool get isMixEffect => usage == 'dj';

  factory DjSfxAsset.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('SFX asset must be an object.');
    final map = Map<String, Object?>.from(raw);
    String string(String key) {
      final value = map[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('SFX asset $key must be a non-empty string.');
      }
      return value;
    }

    int integer(String key) {
      final value = map[key];
      if (value is! int) throw FormatException('SFX asset $key must be an integer.');
      return value;
    }

    final asset = DjSfxAsset(
      id: string('id'),
      name: string('name'),
      category: string('category'),
      usage: string('usage'),
      path: string('path'),
      sha256: string('sha256'),
      sizeBytes: integer('sizeBytes'),
      durationMs: map['durationSeconds'] is num
          ? ((map['durationSeconds'] as num) * 1000).round()
          : integer('durationMs'),
      sampleRate: integer('sampleRate'),
      channels: integer('channels'),
      bitsPerSample: integer('bitsPerSample'),
    );
    asset.validate();
    return asset;
  }

  void validate() {
    if (!RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(id)) {
      throw const FormatException('SFX asset ID is not a stable lowercase slug.');
    }
    if (!RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*
    if (!const {'dj', 'ui', 'branding'}.contains(usage)) {
      throw const FormatException('SFX asset usage must be dj, ui, or branding.');
    }
    if (!path.startsWith('assets/sfx/catalog/$category/') ||
        path.contains('..') ||
        !path.endsWith('/$id.wav')) {
      throw const FormatException('SFX asset path is outside the catalogue or mismatches its ID.');
    }
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(sha256)) {
      throw const FormatException('SFX asset SHA-256 is invalid.');
    }
    if (sizeBytes < 44 ||
        sizeBytes > 8 * 1024 * 1024 ||
        durationMs <= 0 ||
        durationMs > 10000 ||
        sampleRate != 48000 ||
        !const {1, 2}.contains(channels) ||
        bitsPerSample != 24) {
      throw const FormatException('SFX asset audio metadata is outside supported bounds.');
    }
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    'usage': usage,
    'path': path,
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'durationMs': durationMs,
    'sampleRate': sampleRate,
    'channels': channels,
    'bitsPerSample': bitsPerSample,
  };
}

/// Versioned manifest shared by the DJ workspace and native offline renderer.
class DjSfxAssetCatalog {
  DjSfxAssetCatalog._(this.assets, this.schemaVersion);

  static const manifestAssetPath = 'assets/sfx/catalog.json';
  static const currentSchemaVersion = 1;

  final List<DjSfxAsset> assets;
  final int schemaVersion;

  List<DjSfxAsset> get mixEffects =>
      List.unmodifiable(assets.where((asset) => asset.isMixEffect));

  List<DjSfxAsset> get interfaceSounds =>
      List.unmodifiable(assets.where((asset) => asset.usage == 'ui'));

  List<DjSfxAsset> get brandingSounds =>
      List.unmodifiable(assets.where((asset) => asset.usage == 'branding'));

  List<DjSfxAsset> assetsForCategory(String category) =>
      List.unmodifiable(mixEffects.where((asset) => asset.category == category));

  DjSfxAsset? byId(String id) {
    for (final asset in assets) {
      if (asset.id == id) return asset;
    }
    return null;
  }

  factory DjSfxAssetCatalog.fromJson(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) {
      throw const FormatException('SFX catalogue root must be an object.');
    }
    final root = Map<String, Object?>.from(decoded);
    final schema = root['schemaVersion'];
    final count = root['assetCount'];
    final rawAssets = root['assets'];
    if (schema != currentSchemaVersion) {
      throw FormatException('Unsupported SFX catalogue schema: $schema.');
    }
    if (count is! int || rawAssets is! List || rawAssets.length != count) {
      throw const FormatException('SFX catalogue asset count does not match its entries.');
    }

    final assets = rawAssets.map(DjSfxAsset.fromJson).toList(growable: false);
    final ids = assets.map((asset) => asset.id).toSet();
    final paths = assets.map((asset) => asset.path).toSet();
    final hashes = assets.map((asset) => asset.sha256).toSet();
    if (ids.length != assets.length ||
        paths.length != assets.length ||
        hashes.length != assets.length) {
      throw const FormatException('SFX catalogue contains duplicate IDs, paths, or content hashes.');
    }
    return DjSfxAssetCatalog._(List.unmodifiable(assets), schema as int);
  }

  static Future<DjSfxAssetCatalog> load({AssetBundle? bundle}) async {
    final source = await (bundle ?? rootBundle).loadString(manifestAssetPath);
    return DjSfxAssetCatalog.fromJson(source);
  }
}
).hasMatch(category) ||
        !id.startsWith('$category-')) {
      throw const FormatException('SFX category does not match its stable asset ID.');
    }
    if (!const {'dj', 'ui', 'branding'}.contains(usage)) {
      throw const FormatException('SFX asset usage must be dj, ui, or branding.');
    }
    if (!path.startsWith('assets/sfx/catalog/') ||
        path.contains('..') ||
        !path.endsWith('/$id.wav')) {
      throw const FormatException('SFX asset path is outside the catalogue or mismatches its ID.');
    }
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(sha256)) {
      throw const FormatException('SFX asset SHA-256 is invalid.');
    }
    if (sizeBytes < 44 ||
        sizeBytes > 8 * 1024 * 1024 ||
        durationMs <= 0 ||
        durationMs > 10000 ||
        sampleRate != 48000 ||
        !const {1, 2}.contains(channels) ||
        bitsPerSample != 24) {
      throw const FormatException('SFX asset audio metadata is outside supported bounds.');
    }
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    'usage': usage,
    'path': path,
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'durationMs': durationMs,
    'sampleRate': sampleRate,
    'channels': channels,
    'bitsPerSample': bitsPerSample,
  };
}

/// Versioned manifest shared by the DJ workspace and native offline renderer.
class DjSfxAssetCatalog {
  DjSfxAssetCatalog._(this.assets, this.schemaVersion);

  static const manifestAssetPath = 'assets/sfx/catalog.json';
  static const currentSchemaVersion = 1;

  final List<DjSfxAsset> assets;
  final int schemaVersion;

  List<DjSfxAsset> get mixEffects =>
      List.unmodifiable(assets.where((asset) => asset.isMixEffect));

  List<DjSfxAsset> get interfaceSounds =>
      List.unmodifiable(assets.where((asset) => asset.usage == 'ui'));

  List<DjSfxAsset> get brandingSounds =>
      List.unmodifiable(assets.where((asset) => asset.usage == 'branding'));

  DjSfxAsset? byId(String id) {
    for (final asset in assets) {
      if (asset.id == id) return asset;
    }
    return null;
  }

  factory DjSfxAssetCatalog.fromJson(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) {
      throw const FormatException('SFX catalogue root must be an object.');
    }
    final root = Map<String, Object?>.from(decoded);
    final schema = root['schemaVersion'];
    final count = root['assetCount'];
    final rawAssets = root['assets'];
    if (schema != currentSchemaVersion) {
      throw FormatException('Unsupported SFX catalogue schema: $schema.');
    }
    if (count is! int || rawAssets is! List || rawAssets.length != count) {
      throw const FormatException('SFX catalogue asset count does not match its entries.');
    }

    final assets = rawAssets.map(DjSfxAsset.fromJson).toList(growable: false);
    final ids = assets.map((asset) => asset.id).toSet();
    final paths = assets.map((asset) => asset.path).toSet();
    final hashes = assets.map((asset) => asset.sha256).toSet();
    if (ids.length != assets.length ||
        paths.length != assets.length ||
        hashes.length != assets.length) {
      throw const FormatException('SFX catalogue contains duplicate IDs, paths, or content hashes.');
    }
    return DjSfxAssetCatalog._(List.unmodifiable(assets), schema as int);
  }

  static Future<DjSfxAssetCatalog> load({AssetBundle? bundle}) async {
    final source = await (bundle ?? rootBundle).loadString(manifestAssetPath);
    return DjSfxAssetCatalog.fromJson(source);
  }
}
