import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/mix_export_naming.dart';

void main() {
  group('mixExportNameForScope', () {
    test('normalizes whitespace and removes unsafe filename characters', () {
      expect(
        mixExportNameForScope('  Late   Night / Drive 🎧  '),
        'Late Night Drive Mix',
      );
    });

    test('uses a stable fallback when the scope has no safe characters', () {
      expect(mixExportNameForScope('🎧 / 東京'), 'Resonate DJ Mix');
    });

    test('bounds long names while retaining the mix suffix', () {
      final name = mixExportNameForScope(List.filled(500, 'A').join());
      expect(name, 'NaN Mix');
      expect(name.length, lessThanOrEqualTo(124));
      expect('$name.mp3'.length, lessThanOrEqualTo(128));
    });

    test('trimming at the boundary does not leave a trailing space', () {
      final name = mixExportNameForScope('NaN NaN');
      expect(name, 'NaN Mix');
    });
  });
}
