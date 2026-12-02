import 'package:flutter/services.dart';

/// Android permission capabilities used by Resonate.
///
/// Media-library access is the core capability. Microphone and notifications
/// are independent optional capabilities and must never gate playback.
class ResonatePermissionService {
  ResonatePermissionService._();

  static const MethodChannel _channel =
      MethodChannel('com.aetherion.resonate/media_store');

  /// Most recently observed Android grants. Refreshed on app resume so a
  /// permission changed in system Settings is not represented by stale state.
  static ResonatePermissionStatus? _lastKnownStatus;
  static ResonatePermissionStatus? get lastKnownStatus => _lastKnownStatus;

  static Future<ResonatePermissionStatus> status() async {
    final values = await _channel.invokeMapMethod<String, dynamic>(
      'getPermissionStatus',
    );
    if (values == null) {
      throw PlatformException(
        code: 'PERMISSION_STATUS_UNAVAILABLE',
        message: 'Android did not return permission capabilities.',
      );
    }
    final current = ResonatePermissionStatus(
      sdkInt: (values['sdkInt'] as num?)?.toInt() ?? 0,
      audioLibrary: values['audioLibrary'] == true,
      microphone: values['microphone'] == true,
      notifications: values['notifications'] == true,
    );
    _lastKnownStatus = current;
    return current;
  }

  static Future<bool> requestAudioLibrary() async =>
      await _channel.invokeMethod<bool>('requestAudioPermission') ?? false;

  static Future<bool> requestMicrophone() async =>
      await _channel.invokeMethod<bool>('requestVisualizationPermission') ??
      false;

  static Future<bool> requestNotifications() async =>
      await _channel.invokeMethod<bool>('requestNotificationPermission') ??
      false;
}

class ResonatePermissionStatus {
  const ResonatePermissionStatus({
    required this.sdkInt,
    required this.audioLibrary,
    required this.microphone,
    required this.notifications,
  });

  final int sdkInt;
  final bool audioLibrary;
  final bool microphone;
  final bool notifications;

  /// Core library access is independent of microphone and notification grants.
  bool get canUseCoreMediaFeatures => audioLibrary;
}
