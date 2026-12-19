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

    test('recognizes common headphone and earbud product families', () {
      const names = [
        'Sony WH-1000XM5',
        'Sony WF-1000XM4',
        'Bose QuietComfort Ultra',
        'Jabra Elite 8 Active',
        'Samsung Galaxy Buds2 Pro',
        'Google Pixel Buds Pro',
        'Huawei FreeBuds Pro',
        'Sennheiser Momentum 4',
        'Anker Soundcore Liberty 4',
        'Beats Studio Pro',
        'Oraimo FreePods 4',
        'Xiaomi Redmi Buds 5',
        'OPPO Enco Air',
        'OnePlus Buds Pro',
        'Nothing Ear',
      ];
      for (final name in names) {
        final result = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
          'bluetooth_a2dp',
          name,
        );
        expect(result.$1, AudioOutputRoute.headphones, reason: name);
        expect(result.$2.$1, 6, reason: name);
      }
    });

    test('recognizes common portable speakers and home audio families', () {
      const names = [
        'JBL Charge 5',
        'JBL Flip 6',
        'JBL PartyBox 310',
        'Sony SRS-XB43',
        'Bose SoundLink Revolve',
        'Soundcore Motion Boom',
        'Marshall Emberton',
        'Sonos Roam',
        'Harman Kardon Onyx',
        'LG XBOOM',
        'Samsung HW-Q800',
        'Yamaha RX-V6A',
        'Denon AVR-X1700H',
        'Edifier R1280DB',
      ];
      for (final name in names) {
        final result = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
          'bluetooth_a2dp',
          name,
        );
        expect(result.$1, AudioOutputRoute.externalSpeaker, reason: name);
        expect(result.$2.$1, 7, reason: name);
      }
    });

    test('does not infer a product category from manufacturer alone', () {
      for (final name in ['Sony', 'JBL', 'Bose', 'Samsung', 'Yamaha']) {
        final result = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
          'bluetooth_a2dp',
          name,
        );
        expect(result.$1, AudioOutputRoute.bluetooth, reason: name);
        expect(result.$2.$1, 0, reason: name);
      }
    });

    test('does not classify a generic Bluetooth speaker as headphones', () {
      final result = AudioOutputRouteService.classifyActiveOutputRouteForTesting(
        'bluetooth_a2dp',
        'Bluetooth Speaker',
      );
      expect(result.$1, AudioOutputRoute.externalSpeaker);
      expect(result.$2.$1, 7);
      expect(result.$2.$2, 0.90);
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
