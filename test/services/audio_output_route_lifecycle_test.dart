import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/audio_output_route.dart';

void main() {
  test('empty available-device list remains unresolved, not built-in speaker', () {
    expect(
      AudioOutputRouteService.classifyUnresolvedOutputTypesForTesting(
        const <AudioDeviceType>[],
      ),
      AudioOutputRoute.unknown,
    );
  });

  test('only built-in available outputs permit the speaker fallback', () {
    expect(
      AudioOutputRouteService.classifyUnresolvedOutputTypesForTesting([
        AudioDeviceType.builtInSpeaker,
        AudioDeviceType.builtInEarpiece,
      ]),
      AudioOutputRoute.builtInSpeaker,
    );
  });

  test('a connected Bluetooth output does not identify the active route', () {
    expect(
      AudioOutputRouteService.classifyUnresolvedOutputTypesForTesting([
        AudioDeviceType.builtInSpeaker,
        AudioDeviceType.bluetoothA2dp,
      ]),
      AudioOutputRoute.unknown,
    );
  });


  test('retains a confirmed Bluetooth route while selected route is temporarily unresolved', () {
    expect(
      AudioOutputRouteService.shouldRetainLastKnownRouteForTesting(
        [AudioDeviceType.builtInSpeaker, AudioDeviceType.bluetoothA2dp],
        AudioOutputRoute.bluetooth,
      ),
      isTrue,
    );
  });

  test('retains a confirmed route when OEM reports a transient empty device list', () {
    expect(
      AudioOutputRouteService.shouldRetainLastKnownRouteForTesting(
        const <AudioDeviceType>[],
        AudioOutputRoute.bluetooth,
      ),
      isTrue,
    );
  });

  test('built-in-only outputs permit replacing a disconnected Bluetooth route', () {
    expect(
      AudioOutputRouteService.shouldRetainLastKnownRouteForTesting(
        [AudioDeviceType.builtInSpeaker, AudioDeviceType.builtInEarpiece],
        AudioOutputRoute.bluetooth,
      ),
      isFalse,
    );
  });

  test('does not retain an unknown route without confirmed history', () {
    expect(
      AudioOutputRouteService.shouldRetainLastKnownRouteForTesting(
        [AudioDeviceType.builtInSpeaker, AudioDeviceType.bluetoothA2dp],
        AudioOutputRoute.unknown,
      ),
      isFalse,
    );
  });

  test('selected output route is refreshed when app resumes', () {
    expect(
      AudioOutputRouteService.shouldRefreshOnLifecycleState(
        AppLifecycleState.resumed,
      ),
      isTrue,
    );
  });

  test('background lifecycle transitions do not trigger route refresh', () {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      expect(
        AudioOutputRouteService.shouldRefreshOnLifecycleState(state),
        isFalse,
        reason: 'Unexpected refresh for $state',
      );
    }
  });
}
