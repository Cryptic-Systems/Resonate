import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/audio_output_route.dart';

void main() {
  group('car Bluetooth endpoint classification', () {
    test('recognizes explicit car integration names', () {
      for (final name in [
        'Android Auto',
        'CarPlay',
        'Toyota Car Audio',
        'Ford Sync',
        'Uconnect',
        'Entune',
        'BMW Multimedia',
      ]) {
        expect(
          AudioOutputRouteService.looksLikeCarBluetoothEndpoint(
            name,
            AudioDeviceType.bluetoothA2dp,
          ),
          isTrue,
          reason: name,
        );
      }
    });

    test('does not classify generic words or manufacturer names as a car', () {
      for (final name in [
        'Caroline Headphones',
        'AutoTune Speaker',
        'Sync Wireless',
        'Ford',
        'Kia',
        'GM Audio',
        'Sony WH-1000XM5',
        'JBL Charge 5',
        'Bluetooth Speaker',
        '',
      ]) {
        expect(
          AudioOutputRouteService.looksLikeCarBluetoothEndpoint(
            name,
            AudioDeviceType.bluetoothA2dp,
          ),
          isFalse,
          reason: name,
        );
      }
    });

    test('does not apply name heuristics to non-Bluetooth outputs', () {
      for (final type in [
        AudioDeviceType.builtInSpeaker,
        AudioDeviceType.wiredHeadphones,
        AudioDeviceType.usbAudio,
        AudioDeviceType.hdmi,
      ]) {
        expect(
          AudioOutputRouteService.looksLikeCarBluetoothEndpoint(
            'Android Auto Car Audio',
            type,
          ),
          isFalse,
          reason: type.toString(),
        );
      }
    });
  });
}
