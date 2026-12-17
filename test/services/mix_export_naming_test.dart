import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/mix_export_naming.dart';

void main() {
  group('mixExportNameForScope', () {
    test('normalizes whitespace and removes unsafe filename characters', () {
      expect(mixExportNameForScope('  Late   Night / Drive 🎧  '), 'Late Night Drive Mix');
    });

    test('uses a stable fallback when the scope has no safe characters', () {
      expect(mixExportNameForScope('🎧 / 東京'), 'Resonate DJ Mix');
    });

    test('bounds long names while retaining the mix suffix', () {
      final repeated = List.filled(500, 'A').join();
      final name = mixExportNameForScope(repeated);
      expect(name, '${List.filled(120, 'A').join()} Mix');
      expect(name.length, lessThanOrEqualTo(124));
      expect('$name.mp3'.length, lessThanOrEqualTo(128));
    });

    test('trimming at the boundary does not leave a trailing space', () {
      final input = '${List.filled(119, 'A').join()} ${List.filled(20, 'B').join()}';
      expect(mixExportNameForScope(input), '${List.filled(119, 'A').join()} Mix');
    });
  });
}
