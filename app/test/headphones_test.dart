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

  group('Windows defaults during a call', () {
    final reads = <bool>[];
    var scans = 0;
    setUp(() {
      reads.clear();
      scans = 0;
    });

    Future<({MediaDevice? input, MediaDevice? output})> check({
      bool followInput = true,
      bool followOutput = true,
      String? mic = 'mic',
      String? speakers = 'usb',
      String? lastInput,
      String? lastOutput,
    }) => changedWindowsDefaults(
      followInput: followInput,
      followOutput: followOutput,
      lastInput: lastInput,
      lastOutput: lastOutput,
      read: ({required input}) async {
        reads.add(input);
        return input ? mic : speakers;
      },
      enumerate: () async {
        scans++;
        return devices;
      },
    );

    test('a headset moving both defaults takes one device snapshot', () async {
      final next = await check(lastInput: 'old', lastOutput: 'old');
      expect(next.input, devices[3]);
      expect(next.output, devices[1]);
      expect(scans, 1);
    });

    test('an unchanged or temporarily absent default never reopens a device', () async {
      const none = (input: null, output: null);
      expect(await check(lastInput: 'mic', lastOutput: 'usb'), none);
      expect(await check(mic: null, speakers: ''), none);
      expect(scans, 0);
    });

    test('an endpoint must appear as the right kind before switching', () async {
      expect(await check(mic: 'usb', speakers: 'mic'), (input: null, output: null));
      expect(await check(mic: 'new', speakers: 'camera'), (input: null, output: null));
      expect((await check(lastOutput: 'usb')).input, devices[3]);
      expect((await check(lastInput: 'mic')).output, devices[1]);
    });

    test('manual choices skip even the Windows lookup', () async {
      expect(await check(followInput: false, followOutput: false), (input: null, output: null));
      expect(reads, isEmpty);
      expect(scans, 0);
      expect(await check(followInput: false), (input: null, output: devices[1]));
      expect(await check(followOutput: false), (input: devices[3], output: null));
      expect(reads, [false, true]);
    });
  });
}
