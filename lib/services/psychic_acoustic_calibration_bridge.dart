import 'package:flutter/services.dart';

import 'audio_effects_bridge.dart';
import 'audio_output_route.dart';
import 'resonate_permission_service.dart';

/// User-driven acoustic calibration bridge. Android owns microphone capture,
/// test-signal playback, native validation and route-bound profile persistence.
class PsychicAcousticCalibrationBridge {
  static const MethodChannel _channel =
      MethodChannel('com.aetherion.resonate/media_store');

  static Future<Map<String, dynamic>?> getProfile() async {
    final route = AudioOutputRouteService.instance;
    await route.start();
    await route.refreshNow();
    await AudioEffectsBridge.setLiveDspOutputDeviceContext(
      route.psychicRouteIdentity,
      route.psychicEffectiveDeviceKind,
    );
    final raw = await _channel.invokeMethod<dynamic>(
      'psychicCalibrationGetProfile',
      {'routeIdentity': route.psychicRouteIdentity},
    );
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  static Future<Map<String, dynamic>> run() async {
    final permitted = await ResonatePermissionService.requestMicrophone();
    if (!permitted) {
      throw PlatformException(
        code: 'PSYCHIC_MICROPHONE_PERMISSION_REQUIRED',
        message: 'Microphone permission is required for acoustic calibration.',
      );
    }
    final route = AudioOutputRouteService.instance;
    await route.start();
    await route.refreshNow();
    await AudioEffectsBridge.setLiveDspOutputDeviceContext(
      route.psychicRouteIdentity,
      route.psychicEffectiveDeviceKind,
    );
    final explicitlySpeakerProfile =
        route.manualPsychicDeviceKind == 9 || route.manualPsychicDeviceKind == 10;
    final supportedSpeakerRoute =
        route.route == AudioOutputRoute.builtInSpeaker ||
        route.route == AudioOutputRoute.externalSpeaker ||
        (route.route == AudioOutputRoute.bluetooth && explicitlySpeakerProfile);
    if (!supportedSpeakerRoute) {
      throw PlatformException(
        code: 'PSYCHIC_CALIBRATION_SPEAKER_ROUTE_REQUIRED',
        message: 'Select a built-in/external speaker, or explicitly classify a Bluetooth speaker as Home stereo or Custom. Headphones and car routes are not supported by this microphone calibration.',
      );
    }
    final routeIdentity = route.psychicRouteIdentity;
    if (routeIdentity <= 0) {
      throw PlatformException(
        code: 'PSYCHIC_CALIBRATION_ROUTE_UNAVAILABLE',
        message: 'Psychic cannot identify the current output route.',
      );
    }
    final raw = await _channel.invokeMethod<dynamic>(
      'psychicCalibrationRun',
      {'routeIdentity': routeIdentity},
    );
    if (raw is! Map) {
      throw PlatformException(
        code: 'PSYCHIC_CALIBRATION_INVALID_RESPONSE',
        message: 'The calibration engine returned no profile.',
      );
    }
    return Map<String, dynamic>.from(raw);
  }

  static Future<void> clear() async {
    final route = AudioOutputRouteService.instance;
    await route.start();
    await route.refreshNow();
    await _channel.invokeMethod<void>(
      'psychicCalibrationClearProfile',
      {'routeIdentity': route.psychicRouteIdentity},
    );
  }
}
