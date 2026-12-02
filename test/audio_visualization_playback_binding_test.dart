import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:resonate/providers/audio_visualization_provider.dart';

class _FakePlayback extends ChangeNotifier {
  bool isPlaying = false;

  void setPlaying(bool value) {
    isPlaying = value;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.aetherion.resonate/audio_effects');
  const mediaChannel = MethodChannel('com.aetherion.resonate/media_store');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, (call) async {
      if (call.method == 'getPermissionStatus') return <String, dynamic>{'sdkInt': 35, 'audioLibrary': true, 'microphone': true, 'notifications': true, 'coreMediaAvailable': true};
      if (call.method == 'requestVisualizationPermission') return true;
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAudioSpectrum') {
        return List<double>.filled(32, 0.64);
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, null);
  });

  test('does not request microphone permission automatically on playback', () async {
    var permissionRequestCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, (call) async {
      if (call.method == 'getPermissionStatus') return <String, dynamic>{'sdkInt': 35, 'audioLibrary': true, 'microphone': false, 'notifications': false, 'coreMediaAvailable': true};
      if (call.method == 'requestVisualizationPermission') { permissionRequestCount++; return true; }
      return null;
    });
    final playback = _FakePlayback();
    final visualization = AudioVisualizationProvider()
      ..bindPlayback(listenable: playback, isPlaying: () => playback.isPlaying);
    playback.setPlaying(true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(permissionRequestCount, 0);
    await visualization.requestVisualizationAccess();
    expect(permissionRequestCount, 1);
    visualization.dispose();
  });

  test('forwards mocked native-channel spectrum while playing and clears on pause', () async {
    final playback = _FakePlayback();
    final visualization = AudioVisualizationProvider()
      ..bindPlayback(
        listenable: playback,
        isPlaying: () => playback.isPlaying,
      );

    playback.setPlaying(true);
    await Future<void>.delayed(const Duration(milliseconds: 140));

    expect(visualization.frequencies.any((value) => value > 0), isTrue);

    playback.setPlaying(false);
    expect(visualization.frequencies.every((value) => value == 0), isTrue);

    visualization.dispose();
  });

  test('clears the shared spectrum when native capture becomes unavailable', () async {
    var captureAvailable = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAudioSpectrum') {
        return captureAvailable ? List<double>.filled(32, 0.8) : <double>[];
      }
      return null;
    });

    final playback = _FakePlayback();
    final visualization = AudioVisualizationProvider()
      ..bindPlayback(
        listenable: playback,
        isPlaying: () => playback.isPlaying,
      );

    playback.setPlaying(true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(visualization.frequencies.any((value) => value > 0), isTrue);

    captureAvailable = false;
    await Future<void>.delayed(const Duration(milliseconds: 140));
    expect(visualization.frequencies.every((value) => value == 0), isTrue);

    visualization.dispose();
  });

  test('refreshes the native visualizer after the app resumes', () async {
    var refreshCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getAudioSpectrum') {
        return List<double>.filled(32, 0.5);
      }
      if (call.method == 'refreshVisualizers') {
        refreshCount++;
        return null;
      }
      return null;
    });

    final playback = _FakePlayback();
    final visualization = AudioVisualizationProvider()
      ..bindPlayback(
        listenable: playback,
        isPlaying: () => playback.isPlaying,
      );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    playback.setPlaying(true);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final beforeResume = refreshCount;
    WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(refreshCount, greaterThan(beforeResume));
    visualization.dispose();
  });
}
