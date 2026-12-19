import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/screens/dj_export_center_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.aetherion.resonate/media_store');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('history shows export creation time from durable job metadata', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'listOfflineMixExports') {
        return [
          {
            'jobId': '550e8400-e29b-41d4-a716-446655440000',
            'displayName': 'Night Drive.mp3',
            'createdAtEpochMs': 1767225600000,
            'status': 'completed',
            'renderedFrames': 48000,
            'totalFrames': 48000,
            'detail': null,
            'outputUri': 'content://media/external/audio/media/42',
          },
        ];
      }
      throw MissingPluginException('Unexpected method: ${call.method}');
    });

    await tester.pumpWidget(
      const MaterialApp(home: DjExportCenterScreen()),
    );
    await tester.pump();

    expect(find.text('Night Drive.mp3'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.textContaining('Created '), findsOneWidget);
    expect(find.text('Saved to Music/Resonate'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
