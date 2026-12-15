import 'package:flutter_test/flutter_test.dart';
import 'package:resonate/providers/bluetooth_provider.dart';

void main() {
  group('Bluetooth endpoint name classification', () {
    test('requires an explicit automotive marker or manufacturer descriptor', () {
      expect(
        BluetoothProvider.classifyDeviceName('Ford Sync'),
        BluetoothAudioContext.car,
      );
      expect(
        BluetoothProvider.classifyDeviceName('Ford   Sync'),
        BluetoothAudioContext.car,
      );
      expect(
        BluetoothProvider.classifyDeviceName('Toyota Car Audio'),
        BluetoothAudioContext.car,
      );
      for (final name in [
        'Ford',
        'Kia',
        'Caroline Headphones',
        'AutoTune Speaker',
        'Sync Wireless',
        'GM Audio',
      ]) {
        expect(
          BluetoothProvider.classifyDeviceName(name),
          isNot(BluetoothAudioContext.car),
          reason: name,
        );
      }
    });

    test('recognizes common headphone and speaker labels', () {
      expect(
        BluetoothProvider.classifyDeviceName('Sony WH-1000XM5'),
        BluetoothAudioContext.headphones,
      );
      expect(
        BluetoothProvider.classifyDeviceName('Oraimo Neckband Headset'),
        BluetoothAudioContext.headphones,
      );
      expect(
        BluetoothProvider.classifyDeviceName('JBL Charge 5 Speaker'),
        BluetoothAudioContext.speaker,
      );
    });

    test('keeps ambiguous and empty endpoint labels conservative', () {
      expect(
        BluetoothProvider.classifyDeviceName('Oraimo Necklace Lite'),
        BluetoothAudioContext.other,
      );
      expect(
        BluetoothProvider.classifyDeviceName(''),
        BluetoothAudioContext.unknown,
      );
    });
  });
}
