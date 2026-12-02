import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/resonate_permission_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.aetherion.resonate/media_store');
  final calls = <String>[];
  Map<String, dynamic> status = <String, dynamic>{
    'sdkInt': 35,
    'audioLibrary': true,
    'microphone': false,
    'notifications': false,
    'coreMediaAvailable': true,
  };

  setUp(() {
    calls.clear();
    channel.setMockMethodCallHandler((call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getPermissionStatus':
          return status;
        case 'requestAudioPermission':
        case 'requestVisualizationPermission':
        case 'requestNotificationPermission':
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    channel.setMockMethodCallHandler(null);
  });

  test('reports core audio access independently from optional grants', () async {
    status = <String, dynamic>{
      'sdkInt': 35,
      'audioLibrary': true,
      'microphone': false,
      'notifications': false,
      'coreMediaAvailable': true,
    };

    final result = await ResonatePermissionService.status();

    expect(result.sdkInt, 35);
    expect(result.audioLibrary, isTrue);
    expect(result.microphone, isFalse);
    expect(result.notifications, isFalse);
    expect(result.canUseCoreMediaFeatures, isTrue);
  });

  test('audio library request uses only the core media permission route', () async {
    expect(await ResonatePermissionService.requestAudioLibrary(), isTrue);
    expect(calls, <String>['requestAudioPermission']);
  });

  test('microphone and notification requests remain independent', () async {
    expect(await ResonatePermissionService.requestMicrophone(), isTrue);
    expect(await ResonatePermissionService.requestNotifications(), isTrue);
    expect(calls, <String>[
      'requestVisualizationPermission',
      'requestNotificationPermission',
    ]);
  });
}
