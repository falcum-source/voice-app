import 'package:flutter_test/flutter_test.dart';
import 'package:destinova/phone_usb.dart';

void main() {
  test('opening settings never installs and existing support skips setup', () async {
    var status = CableStatus.missing;
    final setup = CableSetup(() async => status, () async => throw StateError('unexpected install'));
    expect(await setup.run(), CableStatus.missing);
    for (status in [CableStatus.ready, CableStatus.detected, CableStatus.unavailable]) {
      expect(await setup.run(requested: true), status);
    }
  });

  test('concurrent setup requests share one install and wait for service startup', () async {
    var calls = 0;
    var checks = 0;
    final setup = CableSetup(() async => ++checks < 3 ? CableStatus.missing : CableStatus.ready, () async {
      calls++;
      return true;
    }, delay: Duration.zero);
    final first = setup.run(requested: true);
    final second = setup.run(requested: true);
    expect(await first, CableStatus.ready);
    expect(await second, CableStatus.ready);
    expect(calls, 1);
  });

  test('failed install offers Store and a slow service offers restart', () async {
    var success = false;
    final setup = CableSetup(() async => CableStatus.missing, () async => success, delay: Duration.zero);
    expect(await setup.run(requested: true), CableStatus.store);
    success = true;
    expect(await setup.run(requested: true), CableStatus.restart);
  });

  test('USB IDs stay paired with the right device regardless of key order', () {
    const reply = '<plist><dict><key>DeviceList</key><array>'
        '<dict><key>DeviceID</key><integer>8</integer><key>ConnectionType</key><string>Network</string></dict>'
        '<dict><key>Properties</key><dict><key>ConnectionType</key><string>USB</string>'
        '<key>DeviceID</key><integer>5</integer></dict><key>DeviceID</key><integer>5</integer></dict>'
        '</array></dict></plist>';
    expect(usbDeviceIds(reply).join(','), '5');
  });
}
