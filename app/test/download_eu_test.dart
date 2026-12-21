import 'package:destinova/ui/download_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('EU time zones get the TestFlight beta, others the App Store', () {
    for (final zone in ['Europe/Brussels', 'Europe/Paris', 'Europe/Dublin', 'Atlantic/Canary', 'Asia/Nicosia']) {
      expect(inEu(zone), isTrue, reason: zone);
    }
    for (final zone in ['Europe/London', 'Europe/Istanbul', 'Europe/Moscow', 'Europe/Zurich', 'America/New_York', '']) {
      expect(inEu(zone), isFalse, reason: zone);
    }
  });
}
