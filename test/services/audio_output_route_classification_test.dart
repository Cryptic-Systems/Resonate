import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/services/audio_output_route.dart';

void main() {
  group('active Android output route classification', () {
    test('classifies car audio only when it is the selected route', () {
      final result = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
        'car_audio',
        'Android Audio',
      );
      expect(result.$1, AudioOutputRoute.car);
      expect(result.$2.$1, 8);
    });

    test('uses strict car-name matching only for an active Bluetooth endpoint', () {
      final car = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
        'bluetooth_a2dp',
        'Ford Sync',
      );
      expect(car.$1, AudioOutputRoute.car);

      final headphones = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
        'wired_headphones',
        'Ford Sync',
      );
      expect(headphones.$1, AudioOutputRoute.headphones);

      final speaker = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
        'built_in_speaker',
        'Android Auto',
      );
      expect(speaker.$1, AudioOutputRoute.builtInSpeaker);
    });

    test('does not infer a car from generic Bluetooth names', () {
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
        final result = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
          'bluetooth_a2dp',
          name,
        );
        expect(result.$1, isNot(AudioOutputRoute.car), reason: name);
      }
    });

    test('does not let automotive-looking names override wired, USB or speaker routes', () {
      final cases = <(String, AudioOutputRoute)>[
        ('wired_headphones', AudioOutputRoute.headphones),
        ('usb_audio', AudioOutputRoute.externalSpeaker),
        ('built_in_speaker', AudioOutputRoute.builtInSpeaker),
        ('hdmi', AudioOutputRoute.externalSpeaker),
      ];
      for (final item in cases) {
        expect(
          AudioOutputRouteService.classifyActiveOutputRouteForTesting(
            item.$1,
            'Toyota Car Audio',
          ).$1,
          item.$2,
          reason: item.$1,
        );
      }
    });

    test('reports the evidence used for an active route classification', () {
      expect(
        AudioOutputRouteService.classificationEvidenceForTesting(
          'car_audio',
          'Android Audio',
        ),
        'android_selected_car_audio_type',
      );
      expect(
        AudioOutputRouteService.classificationEvidenceForTesting(
          'bluetooth_a2dp',
          'Ford Sync',
        ),
        'bluetooth_device_name_car_heuristic',
      );
      expect(
        AudioOutputRouteService.classificationEvidenceForTesting(
          'bluetooth_a2dp',
          'Oraimo Necklace Lite',
        ),
        'bluetooth_device_name_headphone_heuristic',
      );
      expect(
        AudioOutputRouteService.classificationEvidenceForTesting(
          'built_in_speaker',
          'Android Auto',
        ),
        'android_selected_device_type',
      );
    });

    test('recognizes a Bluetooth neckband as headphones with confident Psychic profile', () {
      final result = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
        'bluetooth_a2dp',
        'Oraimo Necklace Lite',
      );
      expect(result.$1, AudioOutputRoute.headphones);
      expect(result.$2.$1, 6);
      expect(result.$2.$2, 0.95);
    });

    test('does not classify a generic Bluetooth speaker as headphones', () {
      final result = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
        'bluetooth_a2dp',
        'Bluetooth Speaker',
      );
      expect(result.$1, AudioOutputRoute.bluetooth);
      expect(result.$2.$1, 0);
      expect(result.$2.$2, 0.0);
    });
  });

  group('legacy Bluetooth name helper constraints', () {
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
