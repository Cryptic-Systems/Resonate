/// Produces a predictable, bounded filename stem for offline DJ mix exports.
String mixExportNameForScope(String scopeLabel) {
  final normalizedName = scopeLabel
      .replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
  // The ASCII allowlist makes character count equal UTF-8 byte count.
  final safeName = normalizedName.length > 120
      ? normalizedName.substring(0, 120).trimRight()
      : normalizedName;
  return safeName.isEmpty ? 'Resonate DJ Mix' : '$safeName Mix';
}
