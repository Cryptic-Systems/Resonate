import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/audio_output_route.dart';
import '../services/backup_change_tracker.dart';

class BluetoothSettings {
  bool enabled;
  bool resumeOnConnect;
  bool pauseOnDisconnect;
  int mediaButtonBehavior;

  BluetoothSettings({
    this.enabled = true,
    this.resumeOnConnect = false,
    this.pauseOnDisconnect = false,
    this.mediaButtonBehavior = 0,
  });

  Map<String, dynamic> toMap() {
    return {
      'enabled': enabled,
      'resumeOnConnect': resumeOnConnect,
      'pauseOnDisconnect': pauseOnDisconnect,
      'mediaButtonBehavior': mediaButtonBehavior,
    };
  }

  factory BluetoothSettings.fromMap(
    Map<String, dynamic> map,
  ) {
    return BluetoothSettings(
      enabled: map['enabled'] ?? true,
      resumeOnConnect: map['resumeOnConnect'] ?? false,
      pauseOnDisconnect: map['pauseOnDisconnect'] ?? false,
      mediaButtonBehavior: map['mediaButtonBehavior'] ?? 0,
    );
  }
}

enum BluetoothAudioContext { unknown, headphones, car, speaker, other }

class BluetoothProvider extends ChangeNotifier {
  late BluetoothSettings _settings;

  bool _bluetoothConnected = false;
  String _connectedDeviceName = '';
  BluetoothAudioContext _audioContext = BluetoothAudioContext.unknown;
  bool _contextExplorationAdjust = true;
  final AudioOutputRouteService _outputRoute = AudioOutputRouteService.instance;

  int _buttonPressCount = 0;
  DateTime _lastButtonPress = DateTime.now();

  BluetoothProvider() {
    _settings = BluetoothSettings();

    _loadBluetoothSettings();
    _initializeBluetoothListeners();
  }

  // ---------------------------------------------------------------------------
  // GETTERS
  // ---------------------------------------------------------------------------

  BluetoothSettings get settings => _settings;

  bool get bluetoothConnected => _bluetoothConnected;

  String get connectedDeviceName => _connectedDeviceName;

  BluetoothAudioContext get audioContext => _audioContext;

  bool get contextExplorationAdjust => _contextExplorationAdjust;

  String get audioContextLabel => switch (_audioContext) {
        BluetoothAudioContext.headphones => 'Headphones',
        BluetoothAudioContext.car => 'Car / vehicle',
        BluetoothAudioContext.speaker => 'Speaker',
        BluetoothAudioContext.other => 'Other device',
        BluetoothAudioContext.unknown => 'Unknown',
      };

  String get audioContextHint => switch (_audioContext) {
        BluetoothAudioContext.car =>
          'Car mode: slightly lower exploration and safer skips.',
        BluetoothAudioContext.headphones =>
          'Headphones: full local companion behavior.',
        BluetoothAudioContext.speaker =>
          'Speaker: prefers familiar, lower-risk picks.',
        _ => 'Connect a device to classify listening context.',
      };

  bool get isEnabled => _settings.enabled;

  bool get resumeOnConnect => _settings.resumeOnConnect;

  bool get pauseOnDisconnect => _settings.pauseOnDisconnect;

  // ---------------------------------------------------------------------------
  // LOAD SETTINGS
  // ---------------------------------------------------------------------------

  Future<void> _loadBluetoothSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final enabled =
          prefs.getBool('bt_enabled') ?? true;

      final resumeOnConnect =
          prefs.getBool('bt_resume_on_connect') ?? false;

      final pauseOnDisconnect =
          prefs.getBool('bt_pause_on_disconnect') ?? false;

      final mediaButtonBehavior =
          prefs.getInt('bt_button_behavior') ?? 0;

      _settings = BluetoothSettings(
        enabled: enabled,
        resumeOnConnect: resumeOnConnect,
        pauseOnDisconnect: pauseOnDisconnect,
        mediaButtonBehavior: mediaButtonBehavior,
      );

      notifyListeners();
    } catch (e) {
      debugPrint(
        'Error loading Bluetooth settings: $e',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // SAVE SETTINGS
  // ---------------------------------------------------------------------------

  Future<void> _saveBluetoothSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      await prefs.setBool(
        'bt_enabled',
        _settings.enabled,
      );

      await prefs.setBool(
        'bt_resume_on_connect',
        _settings.resumeOnConnect,
      );

      await prefs.setBool(
        'bt_pause_on_disconnect',
        _settings.pauseOnDisconnect,
      );

      await prefs.setInt(
        'bt_button_behavior',
        _settings.mediaButtonBehavior,
      );
      BackupChangeTracker.changed();
    } catch (e) {
      debugPrint(
        'Error saving Bluetooth settings: $e',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // INITIALIZE BLUETOOTH
  // ---------------------------------------------------------------------------

  void _initializeBluetoothListeners() {
    // Route intelligence must describe the endpoint actually rendering audio,
    // not whichever connected output AudioSession happens to return first.
    _outputRoute.addListener(_syncFromActiveOutputRoute);
    _syncFromActiveOutputRoute();
    unawaited(_outputRoute.start());
  }

  /// Refresh the authoritative Media3 route rather than scanning the set of
  /// available endpoints, which may include connected but inactive devices.
  Future<void> refreshConnectedDevices() async {
    await _outputRoute.refreshNow();
    _syncFromActiveOutputRoute();
  }

  void _syncFromActiveOutputRoute() {
    final route = _outputRoute.route;
    final isBluetooth = _outputRoute.isBluetoothTransport;
    final name = isBluetooth ? _outputRoute.deviceLabel.trim() : '';
    final context = switch (route) {
      AudioOutputRoute.car => BluetoothAudioContext.car,
      AudioOutputRoute.headphones => BluetoothAudioContext.headphones,
      AudioOutputRoute.bluetooth =>
        classifyDeviceName(name) == BluetoothAudioContext.unknown
            ? BluetoothAudioContext.other
            : classifyDeviceName(name),
      AudioOutputRoute.externalSpeaker ||
      AudioOutputRoute.builtInSpeaker => BluetoothAudioContext.speaker,
      AudioOutputRoute.unknown => BluetoothAudioContext.unknown,
    };
    final changed = _bluetoothConnected != isBluetooth ||
        _connectedDeviceName != name ||
        _audioContext != context;
    _bluetoothConnected = isBluetooth;
    _connectedDeviceName = name;
    _audioContext = context;
    if (changed) notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // BLUETOOTH SETTINGS
  // ---------------------------------------------------------------------------

  Future<void> toggleBluetooth(
    bool enabled,
  ) async {
    _settings.enabled = enabled;

    await _saveBluetoothSettings();

    notifyListeners();
  }

  Future<void> toggleResumeOnConnect(
    bool enabled,
  ) async {
    _settings.resumeOnConnect = enabled;

    await _saveBluetoothSettings();

    notifyListeners();
  }

  Future<void> togglePauseOnDisconnect(
    bool enabled,
  ) async {
    _settings.pauseOnDisconnect = enabled;

    await _saveBluetoothSettings();

    notifyListeners();
  }

  Future<void> setMediaButtonBehavior(
    int behavior,
  ) async {
    _settings.mediaButtonBehavior = behavior;

    await _saveBluetoothSettings();

    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // BLUETOOTH CONNECTION STATE
  // ---------------------------------------------------------------------------

  /// Name-only classification is deliberately conservative and is used
  /// only after the native route has already established Bluetooth transport.
  static BluetoothAudioContext classifyDeviceName(String name) {
    final normalized = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\\s+'), ' ');
    if (normalized.isEmpty) return BluetoothAudioContext.unknown;

    const explicitCarMarkers = [
      'android auto',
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
    if (explicitCarMarkers.any(normalized.contains)) {
      return BluetoothAudioContext.car;
    }

    const manufacturers = [
      'toyota', 'honda', 'ford', 'bmw', 'mercedes', 'hyundai', 'kia',
      'subaru', 'nissan', 'mazda', 'volkswagen', 'audi', 'chevrolet',
    ];
    const vehicleDescriptors = [
      'audio', 'stereo', 'multimedia', 'handsfree', 'hands free',
      'bluetooth', 'head unit',
    ];
    final tokens = normalized.split(' ').toSet();
    if (manufacturers.any(tokens.contains) &&
        vehicleDescriptors.any(normalized.contains)) {
      return BluetoothAudioContext.car;
    }

    if (any(normalized, const [
      'headphone', 'headset', 'buds', 'airpods', 'earphone', 'wh ',
      'sony wh', 'bose qc', 'quietcomfort', 'galaxy buds', 'pixel buds',
      'freebuds', 'earbuds', 'jabra elite', 'beats studio',
    ])) {
      return BluetoothAudioContext.headphones;
    }
    if (any(normalized, const [
      'speaker', 'soundbar', 'homepod', 'echo', 'nest audio', 'jbl charge',
      'ue boom', 'marshall',
    ])) {
      return BluetoothAudioContext.speaker;
    }
    return BluetoothAudioContext.other;
  }

  static bool any(String text, List<String> keys) {
    for (final k in keys) {
      if (text.contains(k)) return true;
    }
    return false;
  }

  void handleBluetoothConnected(
    String deviceName,
  ) {
    _bluetoothConnected = true;
    _connectedDeviceName = deviceName;
    _audioContext = classifyDeviceName(deviceName);

    debugPrint(
      'Bluetooth connected: $deviceName (${_audioContext.name})',
    );

    notifyListeners();
  }

  void handleBluetoothDisconnected() {
    _bluetoothConnected = false;
    _connectedDeviceName = '';
    _audioContext = BluetoothAudioContext.unknown;

    debugPrint(
      'Bluetooth disconnected',
    );

    notifyListeners();
  }

  Future<void> setContextExplorationAdjust(bool enabled) async {
    _contextExplorationAdjust = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('bt_context_exploration', enabled);
      BackupChangeTracker.changed();
    } catch (_) {}
    notifyListeners();
  }

  /// Suggested exploration offset for Intelligence (-15..+10).
  int get explorationBias {
    // Context comes from the selected output route. Wired and built-in
    // speakers are valid listening contexts even though they are not Bluetooth.
    if (!_contextExplorationAdjust ||
        _audioContext == BluetoothAudioContext.unknown) return 0;
    return switch (_audioContext) {
      BluetoothAudioContext.car => -12,
      BluetoothAudioContext.speaker => -8,
      BluetoothAudioContext.headphones => 0,
      BluetoothAudioContext.other => -4,
      BluetoothAudioContext.unknown => 0,
    };
  }


  // ---------------------------------------------------------------------------
  // MEDIA BUTTON HANDLING
  // ---------------------------------------------------------------------------

  String handleMediaButtonPress() {
    final now = DateTime.now();

    final timeSinceLastPress =
        now.difference(_lastButtonPress).inMilliseconds;

    // More than 300 ms between presses means this is
    // the beginning of a new press sequence.
    if (timeSinceLastPress > 300) {
      _buttonPressCount = 1;
    } else {
      _buttonPressCount++;
    }

    _lastButtonPress = now;

    switch (_settings.mediaButtonBehavior) {
      case 0:
        // Single tap = Play/Pause
        // Double tap = Next
        // Triple tap = Previous

        if (_buttonPressCount == 1) {
          return 'play_pause';
        }

        if (_buttonPressCount == 2) {
          return 'next';
        }

        if (_buttonPressCount >= 3) {
          _buttonPressCount = 0;
          return 'previous';
        }

        return 'play_pause';

      case 1:
        // Always Play/Pause
        return 'play_pause';

      case 2:
        // Always Next
        return 'next';

      default:
        return 'play_pause';
    }
  }

  // ---------------------------------------------------------------------------
  // MEDIA BUTTON DESCRIPTION
  // ---------------------------------------------------------------------------

  String getButtonBehaviorDescription(
    int behavior,
  ) {
    switch (behavior) {
      case 0:
        return 'Single tap: Play/Pause, Double: Next, Triple: Previous';

      case 1:
        return 'Always Play/Pause';

      case 2:
        return 'Always Next';

      default:
        return 'Unknown';
    }
  }

  // ---------------------------------------------------------------------------
  // CONNECTION STATUS
  // ---------------------------------------------------------------------------

  String getConnectionStatus() {
    if (!_bluetoothConnected) {
      return 'No device connected';
    }

    return 'Connected to $_connectedDeviceName';
  }

  @override
  void dispose() {
    _outputRoute.removeListener(_syncFromActiveOutputRoute);
    super.dispose();
  }
}
