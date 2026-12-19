import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_effects_bridge.dart';
import 'media3_playback_client.dart';
import 'resonate_diagnostics.dart';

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

/// Tracks the selected Media3 AudioTrack output route.
///
/// AudioSession exposes available outputs, which can include connected but
/// inactive endpoints. The selected AudioTrack route is authoritative; when it
/// is unresolved, classification stays conservative.
class AudioOutputRouteService extends ChangeNotifier with WidgetsBindingObserver {
  AudioOutputRouteService._();
  static final AudioOutputRouteService instance = AudioOutputRouteService._();

  AudioOutputRoute _route = AudioOutputRoute.unknown;
  String _deviceLabel = '';
  int _psychicDetectedDeviceKind = 0;
  double _psychicDetectionConfidence = 0;
  int? _routeDeviceId;
  String _activeDeviceType = 'unknown';
  int? _manualPsychicDeviceKind;
  StreamSubscription<AudioDevicesChangedEvent>? _sub;
  StreamSubscription<Media3PlaybackState>? _media3RouteSub;
  String _lastObservedNativeRoute = '';
  bool _started = false;
  Future<void>? _startFuture;
  Timer? _startRetry;
  Timer? _debounce;
  Timer? _routePoll;
  DateTime? _lastRefreshAt;
  Future<void>? _refreshInFlight;
  bool _refreshPending = false;

  AudioOutputRoute get route => _route;
  String get deviceLabel => _deviceLabel;
  String get activeDeviceType => _activeDeviceType;
  bool get isBluetoothTransport => _activeDeviceType.startsWith('bluetooth_');

  /// Psychic's conservative route classification; values match its C ABI.
  int get psychicDetectedDeviceKind => _psychicDetectedDeviceKind;
  double get psychicDetectionConfidence => _psychicDetectionConfidence;
  int? get manualPsychicDeviceKind => _manualPsychicDeviceKind;
  int get psychicEffectiveDeviceKind =>
      _manualPsychicDeviceKind ?? _psychicDetectedDeviceKind;

  /// Stable opaque identity for this physical output route, not a hardware ID.
  int get psychicRouteIdentity {
    final source =
        '${_route.name}|${_routeDeviceId ?? 0}|${_deviceLabel.trim().toLowerCase()}';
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

  Future<void> start() {
    if (_started) return Future<void>.value();
    // Coalesce concurrent startup requests and allow retry after a failed
    // initialization. The started flag is committed only after listeners and
    // polling have been installed successfully.
    return _startFuture ??= _startInternal().whenComplete(() {
      _startFuture = null;
    });
  }

  Future<void> _startInternal() async {
    WidgetsBinding.instance.addObserver(this);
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
      await _media3RouteSub?.cancel();
      _media3RouteSub = Media3PlaybackClient(recordDiagnostics: false).states.listen((state) {
        final route = state.activeOutputRoute;
        final signature = [
          route['deckId'] ?? '',
          route['routeDeviceId'] ?? '',
          route['deviceType'] ?? 'unknown',
          route['deviceName'] ?? '',
        ].join('|');
        if (signature != _lastObservedNativeRoute) {
          _lastObservedNativeRoute = signature;
          unawaited(refreshNow());
        }
      }, onError: (Object error) {
        debugPrint('AudioOutputRouteService Media3 route stream failed: $error');
      });
      await _sub?.cancel();
      _sub = session.devicesChangedEventStream.listen((_) {
        // Debounce OEM bursts of device add/remove during BT handshakes.
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 280), () {
          unawaited(refresh(session));
        });
      });
      // Device-availability callbacks do not cover every route-selection
      // change between already-connected endpoints. Poll the actual Media3
      // AudioTrack route so switching between two paired outputs is observed.
      _routePoll?.cancel();
      _routePoll = Timer.periodic(const Duration(seconds: 2), (_) {
        unawaited(refresh(session));
      });
      _startRetry?.cancel();
      _startRetry = null;
      _started = true;
    } catch (e) {
      _started = false;
      WidgetsBinding.instance.removeObserver(this);
      _debounce?.cancel();
      _debounce = null;
      _routePoll?.cancel();
      _routePoll = null;
      await _sub?.cancel();
      _sub = null;
      await _media3RouteSub?.cancel();
      _media3RouteSub = null;
      debugPrint('AudioOutputRouteService.start failed; retrying shortly: $e');
      _startRetry ??= Timer(const Duration(seconds: 5), () {
        _startRetry = null;
        unawaited(start());
      });
    }
  }

  Future<void> refresh([AudioSession? session]) {
    final inFlight = _refreshInFlight;
    if (inFlight != null) {
      // Native route reads can overlap (polling, Media3 state and device
      // callbacks). Coalesce them so a slower stale null result cannot overwrite
      // a newer confirmed Bluetooth route.
      _refreshPending = true;
      return inFlight;
    }

    final operation = _refreshInternal(session);
    late final Future<void> tracked;
    tracked = operation.whenComplete(() {
      if (identical(_refreshInFlight, tracked)) _refreshInFlight = null;
      if (_refreshPending) {
        _refreshPending = false;
        _lastRefreshAt = null;
        unawaited(refresh(session));
      }
    });
    _refreshInFlight = tracked;
    return tracked;
  }

  Future<void> _refreshInternal([AudioSession? session]) async {
    final now = DateTime.now();
    if (_lastRefreshAt != null &&
        now.difference(_lastRefreshAt!) < const Duration(milliseconds: 120)) {
      return;
    }
    _lastRefreshAt = now;
    try {
      session ??= await AudioSession.instance;
      // AudioSession.getDevices() reports available outputs, not necessarily
      // the endpoint currently rendering this Media3 stream. Query Media3's
      // selected AudioTrack route first; inspect available outputs only when
      // Android has not resolved an active track route yet.
      final activeRoute = await AudioEffectsBridge.getActiveAudioOutputRoute();
      final devices = activeRoute == null
          ? (await session.getDevices(includeInputs: false, includeOutputs: true))
              .toList()
          : const <AudioDevice>[];
      // A newer route/device event arrived while this native query was in
      // flight. Discard this potentially stale snapshot and let the coalesced
      // follow-up read apply the newest selected route instead.
      if (_refreshPending) return;

      final retainLastKnownRoute = activeRoute == null &&
          shouldRetainLastKnownRouteForTesting(
            devices.map((device) => device.type),
            _route,
          );
      final next = activeRoute == null
          ? (retainLastKnownRoute ? _route : _classifyUnresolvedOutputs(devices))
          : _classifyActiveOutputRoute(
              activeRoute['deviceType'] as String? ?? 'unknown',
              activeRoute['deviceName'] as String? ?? '',
            ).$1;
      final routeDeviceId = retainLastKnownRoute
          ? _routeDeviceId
          : activeRoute?['routeDeviceId'] as int?;
      final activeDeviceType = retainLastKnownRoute
          ? _activeDeviceType
          : activeRoute?['deviceType'] as String? ?? 'unknown';
      final label = retainLastKnownRoute
          ? _deviceLabel
          : activeRoute == null
              ? (next == AudioOutputRoute.builtInSpeaker ? 'Built-in' : 'Route unresolved')
              : ((activeRoute['deviceName'] as String?)?.trim().isNotEmpty == true
                  ? (activeRoute['deviceName'] as String).trim()
                  : next.name);
      final psychic = retainLastKnownRoute
          ? (_psychicDetectedDeviceKind, _psychicDetectionConfidence)
          : activeRoute == null
              ? (next == AudioOutputRoute.builtInSpeaker ? (1, 0.78) : (0, 0.0))
              : _classifyActiveOutputRoute(
                  activeRoute['deviceType'] as String? ?? 'unknown',
                  activeRoute['deviceName'] as String? ?? '',
                ).$2;
      final classificationEvidence = retainLastKnownRoute
          ? 'last_confirmed_route_retained_while_selected_route_unresolved'
          : activeRoute == null
              ? 'available_outputs_fallback'
              : _classificationEvidence(
                  activeDeviceType,
                  activeRoute['deviceName'] as String? ?? '',
                );
      if (next != _route || label != _deviceLabel ||
          routeDeviceId != _routeDeviceId ||
          activeDeviceType != _activeDeviceType ||
          psychic.$1 != _psychicDetectedDeviceKind ||
          psychic.$2 != _psychicDetectionConfidence) {
        _route = next;
        _deviceLabel = label;
        _routeDeviceId = routeDeviceId;
        _activeDeviceType = activeDeviceType;
        _psychicDetectedDeviceKind = psychic.$1;
        _psychicDetectionConfidence = psychic.$2;
        debugPrint('AudioOutputRoute → $routeLabel ($label)');
        // Keep the selected native route details in the local flight recorder.
        // Available-but-inactive devices are never included in this event.
        unawaited(ResonateDiagnostics.record('audio_route_state_changed', {
          'route': next.name,
          'deviceType': activeDeviceType,
          'classificationEvidence': classificationEvidence,
          if (routeDeviceId != null) 'routeDeviceId': routeDeviceId,
          'deviceName': label.length > 80 ? label.substring(0, 80) : label,
          'psychicDeviceKind': psychic.$1,
          'psychicConfidence': psychic.$2,
        }));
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
  Future<void> refreshNow() {
    _lastRefreshAt = null;
    return refresh();
  }

  @visibleForTesting
  static bool shouldRefreshOnLifecycleState(AppLifecycleState state) =>
      state == AppLifecycleState.resumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (shouldRefreshOnLifecycleState(state) && _started) {
      unawaited(refreshNow());
    }
  }

  static AudioOutputRoute _classifyUnresolvedOutputs(List<AudioDevice> devices) =>
      classifyUnresolvedOutputTypesForTesting(
        devices.map((device) => device.type),
      );

  @visibleForTesting
  static bool shouldRetainLastKnownRouteForTesting(
    Iterable<AudioDeviceType> availableTypes,
    AudioOutputRoute lastKnownRoute,
  ) {
    if (lastKnownRoute == AudioOutputRoute.unknown) return false;
    final types = availableTypes.toList(growable: false);
    final onlyBuiltInOutputs = types.isNotEmpty &&
        types.every((type) =>
            type == AudioDeviceType.builtInSpeaker ||
            type == AudioDeviceType.builtInEarpiece);
    // A built-in-only list is useful disconnect evidence. Any external endpoint
    // (or an empty transient OEM list) is insufficient to erase a confirmed route.
    return !onlyBuiltInOutputs;
  }

  @visibleForTesting
  static AudioOutputRoute classifyUnresolvedOutputTypesForTesting(
    Iterable<AudioDeviceType> deviceTypes,
  ) {
    final types = deviceTypes.toList(growable: false);
    if (types.isNotEmpty &&
        types.every((type) =>
            type == AudioDeviceType.builtInSpeaker ||
            type == AudioDeviceType.builtInEarpiece)) {
      return AudioOutputRoute.builtInSpeaker;
    }
    return AudioOutputRoute.unknown;
  }

  @visibleForTesting
  static (AudioOutputRoute, (int, double)) classifyActiveOutputRouteForTesting(
    String deviceType,
    String deviceName,
  ) => _classifyActiveOutputRoute(deviceType, deviceName);

  @visibleForTesting
  static String classificationEvidenceForTesting(
    String deviceType,
    String deviceName,
  ) => _classificationEvidence(deviceType, deviceName);

  static String _classificationEvidence(String deviceType, String deviceName) {
    if (deviceType == 'car_audio') return 'android_selected_car_audio_type';
    if (deviceType.startsWith('bluetooth_')) {
      if (_looksLikeCarBluetoothEndpoint(deviceName)) {
        return 'bluetooth_device_name_car_heuristic';
      }
      if (_looksLikeHeadphones(deviceName)) {
        return 'bluetooth_device_name_headphone_heuristic';
      }
      return 'bluetooth_transport_only';
    }
    return deviceType == 'unknown'
        ? 'android_selected_unknown_type'
        : 'android_selected_device_type';
  }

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
        if (_looksLikeExternalSpeaker(deviceName)) {
          return (AudioOutputRoute.externalSpeaker, (7, 0.90));
        }
        // Preserve the external Bluetooth transport as a non-phone route.
        // Unknown Bluetooth products must never inherit the built-in speaker
        // protection profile merely because their product name is unfamiliar.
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

  static String _normalizeDeviceName(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\\s+'), ' ');

  /// Product-family catalogue for common Bluetooth personal-audio devices.
  /// Match distinctive family names, not a manufacturer alone: many brands
  /// sell both headphones and speakers.
  static bool _looksLikeHeadphones(String raw) {
    final n = _normalizeDeviceName(raw);
    if (n.isEmpty) return false;
    const families = [
      'headphone', 'headset', 'earphone', 'earbud', 'buds', 'airpods',
      'neckband', 'necklace', 'iem', 'in ear', 'over ear', 'on ear',
      'sony wh', 'sony wf', 'wh 1000', 'wh xb', 'wf 1000',
      'bose quietcomfort', 'quietcomfort', 'qc35', 'qc45', 'qc ultra',
      'bose 700', 'jabra elite', 'jabra evolve', 'beats studio',
      'beats solo', 'beats fit pro', 'beats flex', 'galaxy buds',
      'pixel buds', 'freebuds', 'huawei freeclip', 'sennheiser momentum',
      'sennheiser hd', 'sennheiser cx', 'soundcore liberty',
      'soundcore life', 'soundcore space', 'anker liberty',
      'skullcandy', 'soundpeats', 'edifier w', 'marshall major',
      'marshall monitor', 'oraimo freepods', 'oraimo riff',
      'oraimo necklace', 'redmi buds', 'xiaomi buds', 'oppo enco',
      'oneplus buds', 'nothing ear', 'nothing ear stick',
    ];
    return families.any(n.contains);
  }

  /// Common portable/home speaker and home-theatre product families.
  /// A manufacturer name by itself is deliberately not enough evidence.
  static bool _looksLikeExternalSpeaker(String raw) {
    final n = _normalizeDeviceName(raw);
    if (n.isEmpty) return false;
    const families = [
      'speaker', 'soundbar', 'sound bar', 'home theatre', 'home theater',
      'home audio', 'av receiver', 'audio receiver', 'stereo system',
      'party speaker', 'partybox', 'boombox', 'subwoofer',
      'jbl charge', 'jbl flip', 'jbl clip', 'jbl go', 'jbl xtreme',
      'jbl boombox', 'jbl partybox', 'jbl authentics', 'jbl bar',
      'sony srs', 'sony ht', 'sony xv', 'bose soundlink',
      'bose home speaker', 'bose smart soundbar', 'soundcore motion',
      'soundcore boom', 'soundcore rave', 'marshall emberton',
      'marshall acton', 'marshall stanmore', 'marshall woburn',
      'sonos', 'harman kardon onyx', 'harman kardon aura',
      'harman kardon go play', 'lg xboom', 'samsung soundbar',
      'samsung hw', 'samsung mx', 'yamaha rx', 'denon avr',
      'marantz nr', 'edifier r', 'edifier s',
    ];
    return families.any(n.contains);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _startRetry?.cancel();
    _debounce?.cancel();
    _routePoll?.cancel();
    unawaited(_sub?.cancel());
    unawaited(_media3RouteSub?.cancel());
    _media3RouteSub = null;
    super.dispose();
  }
}
