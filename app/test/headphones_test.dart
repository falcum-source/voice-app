import 'package:destinova/headphones.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show MediaDevice;

void main() {
  const devices = [
    MediaDevice('camera', 'Headset camera', 'videoinput', null),
    MediaDevice('usb', 'USB Headphones', 'audiooutput', null),
    MediaDevice('default', 'Speakers', 'audiooutput', null),
    MediaDevice('mic', 'Desk microphone', 'audioinput', null),
    MediaDevice('default', 'AirPods', 'audioinput', null),
  ];

  test('the selected output takes precedence over default and microphone', () {
    expect(headphonesFromDevices(devices, outputId: 'usb'), isTrue);
    expect(headphonesFromDevices(devices), isFalse);
    expect(headphonesFromDevices(devices, outputId: 'missing'), isFalse);
  });

  test('missing or unlabelled outputs fall back to the microphone', () {
    final inputs = devices.where((d) => d.kind == 'audioinput').toList();
    expect(headphonesFromDevices(inputs), isTrue);
    expect(headphonesFromDevices(inputs, inputId: 'mic'), isFalse);
    expect(headphonesFromDevices([...inputs, const MediaDevice('default', '', 'audiooutput', null)]), isTrue);
    expect(headphonesFromDevices([devices.first]), isFalse);
    expect(headphonesFromDevices([]), isFalse);
  });
}
