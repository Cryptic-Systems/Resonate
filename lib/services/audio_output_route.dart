import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_effects_bridge.dart';

/// Where audio is actually going — drives EQ / live DSP delivery policy.
enum AudioOutputRoute {
  /// Built-in earpiece / loudspeaker (limited LF, easy to distort).
  builtInSpeaker,

  /// Wired or USB headphones / headset.
  headphones,

  /// Bluetooth A2DP / LE audio / SCO (headphones, buds, etc.).
  bluetooth,

  /// External speaker, soundbar, HDMI, line-out.
  externalSpeaker,

  /// Car / vehicle audio (carAudio type or BT name heuristics).
  car,

  unknown,
}

/// Watches [AudioSession] devices and classifies the active output route.
///
/// Classification is conservative for speaker protection and uses device-name
/// heuristics so car kits that report as generic A2DP still map to [car].
class AudioOutputRouteService extends ChangeNotifier {
  AudioOutputRouteService._();
  static final AudioOutputRouteService instance = AudioOutputRouteService._();

  AudioOutputRoute _route = AudioOutputRoute.unknown;
  String _deviceLabel = '';
  int _psychicDetectedDeviceKind = 0;
  double _psychicDetectionConfidence = 0;
  int? _manualPsychicDeviceKind;
  StreamSubscription<AudioDevicesChangedEvent>? _sub;
  bool _started = false;
  Timer? _debounce;
  DateTime? _lastRefreshAt;

  AudioOutputRoute get route => _route;
  String get deviceLabel => _deviceLabel;

  /// Psychic's conservative route classification; values match its C ABI.
  int get psychicDetectedDeviceKind => _psychicDetectedDeviceKind;
  double get psychicDetectionConfidence => _psychicDetectionConfidence;
  int? get manualPsychicDeviceKind => _manualPsychicDeviceKind;
  int get psychicEffectiveDeviceKind =>
      _manualPsychicDeviceKind ?? _psychicDetectedDeviceKind;

  /// Stable opaque identity for this physical output route, not a hardware ID.
  int get psychicRouteIdentity {
    final source = '${_route.name}|${_deviceLabel.trim().toLowerCase()}';
    // 31-bit FNV-1a keeps the identity stable and MethodChannel-safe.
    var hash = 2166136261;
    for (final unit in source.codeUnits) {
      hash = ((hash ^ unit) * 16777619) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  /// Set an explicit device category when automatic route detection is uncertain.
  /// 1..10 map to Psychic's documented output-device categories; null restores
  /// automatic detection. The host clears any plan built under the old profile.
  Future<void> setManualPsychicDeviceKind(int? kind) async {
    if (kind != null && (kind < 1 || kind > 10)) {
      throw ArgumentError.value(kind, 'kind', 'Expected a Psychic device kind from 1 to 10.');
    }
    if (_manualPsychicDeviceKind == kind) return;
    _manualPsychicDeviceKind = kind;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (kind == null) {
        await prefs.remove('psychic_manual_output_device_kind');
      } else {
        await prefs.setInt('psychic_manual_output_device_kind', kind);
      }
    } catch (error) {
      debugPrint('Could not persist Psychic output-device override: $error');
    }
    notifyListeners();
    if (_started) {
      // Device-profile changes invalidate any plan built for the previous kind.
      unawaited(AudioEffectsBridge.setLiveDspOutputDeviceContext(
        psychicRouteIdentity,
        psychicEffectiveDeviceKind,
      ));
    }
  }

  /// True when aggressive EQ / boost should be tempered (phone speaker).
  bool get needsSpeakerProtection =>
      _route == AudioOutputRoute.builtInSpeaker ||
      _route == AudioOutputRoute.unknown;

  /// True when full DSP potential is appropriate (HP / BT / car / external).
  bool get allowsFullDsp => !needsSpeakerProtection;

  /// Suggested virtual-bass amount for the current route (0–1).
  double get suggestedVirtualBass => switch (_route) {
        AudioOutputRoute.builtInSpeaker => 0.62,
        AudioOutputRoute.unknown => 0.40,
        AudioOutputRoute.headphones => 0.14,
        AudioOutputRoute.bluetooth => 0.18,
        AudioOutputRoute.externalSpeaker => 0.08,
        AudioOutputRoute.car => 0.0, // car systems already have LF energy
      };

  String get routeLabel => switch (_route) {
        AudioOutputRoute.builtInSpeaker => 'Phone speaker',
        AudioOutputRoute.headphones => 'Headphones',
        AudioOutputRoute.bluetooth => 'Bluetooth',
        AudioOutputRoute.externalSpeaker => 'External speaker',
        AudioOutputRoute.car => 'Car audio',
        AudioOutputRoute.unknown => 'Unknown',
      };

  Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      try {
        final prefs = await SharedPreferences.getInstance();
        final savedKind = prefs.getInt('psychic_manual_output_device_kind');
        if (savedKind != null && savedKind >= 1 && savedKind <= 10) {
          _manualPsychicDeviceKind = savedKind;
        }
      } catch (_) {}
      final session = await AudioSession.instance;
      await refresh(session);
      await AudioEffectsBridge.setLiveDspOutputDeviceContext(
        psychicRouteIdentity,
        psychicEffectiveDeviceKind,
      );
      await _sub?.cancel();
      _sub = session.devicesChangedEventStream.listen((_) {
        // Debounce OEM bursts of device add/remove during BT handshakes.
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 280), () {
          unawaited(refresh(session));
        });
      });
    } catch (e) {
      debugPrint('AudioOutputRouteService.start failed: $e');
    }
  }

  Future<void> refresh([AudioSession? session]) async {
    final now = DateTime.now();
    if (_lastRefreshAt != null &&
        now.difference(_lastRefreshAt!) < const Duration(milliseconds: 120)) {
      return;
    }
    _lastRefreshAt = now;
    try {
      session ??= await AudioSession.instance;
      final devices =
          (await session.getDevices(includeInputs: false, includeOutputs: true))
              .toList();
      // AudioSession.getDevices() reports available outputs, not necessarily
      // the endpoint currently rendering this Media3 stream. Use the selected
      // AudioTrack route when resolved; otherwise remain conservative instead
      // of labelling a merely-connected car kit as the active output.
      final activeRoute = await AudioEffectsBridge.getActiveAudioOutputRoute();
      final next = activeRoute == null
          ? _classifyUnresolvedOutputs(devices)
          : _classifyActiveOutputRoute(
              activeRoute['deviceType'] as String? ?? 'unknown',
              activeRoute['deviceName'] as String? ?? '',
            ).$1;
      final label = activeRoute == null
          ? (next == AudioOutputRoute.builtInSpeaker ? 'Built-in' : 'Route unresolved')
          : ((activeRoute['deviceName'] as String?)?.trim().isNotEmpty == true
              ? (activeRoute['deviceName'] as String).trim()
              : next.name);
      final psychic = activeRoute == null
          ? (next == AudioOutputRoute.builtInSpeaker ? (1, 0.78) : (0, 0.0))
          : _classifyActiveOutputRoute(
              activeRoute['deviceType'] as String? ?? 'unknown',
              activeRoute['deviceName'] as String? ?? '',
            ).$2;
      if (next != _route || label != _deviceLabel ||
          psychic.$1 != _psychicDetectedDeviceKind ||
          psychic.$2 != _psychicDetectionConfidence) {
        _route = next;
        _deviceLabel = label;
        _psychicDetectedDeviceKind = psychic.$1;
        _psychicDetectionConfidence = psychic.$2;
        debugPrint('AudioOutputRoute → $routeLabel ($label)');
        // Route identity changes invalidate plans and refresh native device context.
        unawaited(AudioEffectsBridge.setLiveDspOutputDeviceContext(
          psychicRouteIdentity,
          psychicEffectiveDeviceKind,
        ));
        notifyListeners();
      }
    } catch (e) {
      debugPrint('AudioOutputRouteService.refresh failed: $e');
    }
  }

  /// Force a refresh (e.g. after play starts or session attaches).
  Future<void> refreshNow() => refresh();

  static AudioOutputRoute _classifyUnresolvedOutputs(List<AudioDevice> devices) {
    // With no selected AudioTrack route, only the absence of external outputs
    // is conclusive. Multiple available endpoints are not evidence of which one
    // is active, so keep Psychic on its conservative unknown profile.
    if (devices.isEmpty ||
        devices.every((device) =>
            device.type == AudioDeviceType.builtInSpeaker ||
            device.type == AudioDeviceType.builtInEarpiece)) {
      return AudioOutputRoute.builtInSpeaker;
    }
    return AudioOutputRoute.unknown;
  }

  @visibleForTesting
  static (AudioOutputRoute, (int, double)) classifyActiveOutputRouteForTesting(
    String deviceType,
    String deviceName,
  ) => _classifyActiveOutputRoute(deviceType, deviceName);

  static (AudioOutputRoute, (int, double)) _classifyActiveOutputRoute(
    String deviceType,
    String deviceName,
  ) {
    switch (deviceType) {
      case 'car_audio':
        return (AudioOutputRoute.car, (8, 0.98));
      case 'built_in_speaker':
      case 'built_in_earpiece':
        return (AudioOutputRoute.builtInSpeaker, (1, 0.95));
      case 'wired_headset':
      case 'wired_headphones':
      case 'hearing_aid':
      case 'usb_headset':
        return (AudioOutputRoute.headphones, (5, 0.98));
      case 'bluetooth_a2dp':
      case 'bluetooth_sco':
      case 'bluetooth_le':
        if (_looksLikeCarBluetoothEndpoint(deviceName)) {
          return (AudioOutputRoute.car, (8, 0.78));
        }
        if (_looksLikeHeadphones(deviceName)) {
          return (AudioOutputRoute.headphones, (6, 0.95));
        }
        return (AudioOutputRoute.bluetooth, (0, 0.0));
      case 'usb_audio':
        return (AudioOutputRoute.externalSpeaker, (7, 0.95));
      case 'hdmi':
      case 'line_analog':
      case 'external_speaker':
        return (AudioOutputRoute.externalSpeaker, (0, 0.0));
      default:
        return (AudioOutputRoute.unknown, (0, 0.0));
    }
  }

  /// Conservative fallback for head units that expose only a generic
  /// Bluetooth transport. A brand name or a generic word such as "auto",
  /// "sync", or "car" inside an arbitrary product name is not sufficient.
  @visibleForTesting
  static bool looksLikeCarBluetoothEndpoint(
    String raw,
    AudioDeviceType type,
  ) =>
      (type == AudioDeviceType.bluetoothA2dp ||
          type == AudioDeviceType.bluetoothSco ||
          type == AudioDeviceType.bluetoothLe) &&
      _looksLikeCarBluetoothEndpoint(raw);

  static bool _looksLikeCarBluetoothEndpoint(String raw) {
    final normalized = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty) return false;

    const explicitMarkers = [
      'android auto',
      'androidauto',
      'carplay',
      'car audio',
      'car stereo',
      'car kit',
      'car multimedia',
      'vehicle audio',
      'vehicle stereo',
      'uconnect',
      'entune',
      'ford sync',
      'my link',
      'mylink',
      'idrive',
    ];
    if (explicitMarkers.any(normalized.contains)) return true;

    // OEM names are useful only when paired with an audio/vehicle descriptor;
    // "Ford", "Kia", etc. alone can be ordinary Bluetooth device labels.
    const manufacturers = [
      'toyota', 'honda', 'ford', 'bmw', 'mercedes', 'hyundai', 'kia',
      'subaru', 'nissan', 'mazda', 'volkswagen', 'audi', 'chevrolet',
    ];
    const vehicleDescriptors = [
      'audio', 'stereo', 'multimedia', 'handsfree', 'hands free',
      'bluetooth', 'head unit',
    ];
    final nameTokens = normalized.split(' ').toSet();
    final hasManufacturer = manufacturers.any(nameTokens.contains);
    final hasVehicleDescriptor =
        vehicleDescriptors.any(normalized.contains);
    return hasManufacturer && hasVehicleDescriptor;
  }

  static bool _looksLikeHeadphones(String raw) {
    final n = raw.toLowerCase();
    if (n.isEmpty) return false;
    const keys = [
      'headphone',
      'headset',
      'buds',
      'airpods',
      'earphone',
      'wh-',
      'sony wh',
      'quietcomfort',
      'qc35',
      'qc45',
      'qc ultra',
      'jabra elite',
      'beats studio',
      'beats solo',
      'galaxy buds',
      'pixel buds',
      'freebuds',
      'earbuds',
      'iem',
    ];
    return keys.any(n.contains);
  }

  static (int, double) _classifyPsychic(
    List<AudioDevice> devices,
    AudioOutputRoute route,
  ) {
    bool has(AudioDeviceType type) => devices.any((device) => device.type == type);
    if (has(AudioDeviceType.carAudio)) return (8, 0.98);
    if (route == AudioOutputRoute.car) return (8, 0.78);
    if (has(AudioDeviceType.wiredHeadset) ||
        has(AudioDeviceType.wiredHeadphones) ||
        has(AudioDeviceType.hearingAid)) {
      return (5, 0.98);
    }
    if (has(AudioDeviceType.bluetoothA2dp) ||
        has(AudioDeviceType.bluetoothSco) ||
        has(AudioDeviceType.bluetoothLe)) {
      // A Bluetooth transport does not tell us whether the endpoint is a
      // headphone or a portable speaker. Only explicit headphone naming is
      // promoted; ambiguous endpoints retain Psychic's conservative policy.
      for (final device in devices) {
        if (_looksLikeHeadphones(device.name)) return (6, 0.95);
      }
      return (0, 0);
    }
    if (has(AudioDeviceType.usbAudio)) return (7, 0.95);
    if (devices.isEmpty ||
        devices.every((device) =>
            device.type == AudioDeviceType.builtInSpeaker ||
            device.type == AudioDeviceType.builtInEarpiece)) {
      return (1, devices.isEmpty ? 0.78 : 0.95);
    }
    // HDMI/line-out and ambiguous external outputs are deliberately not
    // promoted to a known acoustic profile without a user override.
    return (0, 0);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
