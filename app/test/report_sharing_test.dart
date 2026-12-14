import 'package:destinova/performance.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('live iPhone recording stays private by default', (tester) async {
    expect(PerformanceRecorder.sendsByDefault, const bool.fromEnvironment('TEST_APP'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  test('report consent belongs to one account and uploads require the original session', () {
    expect(PerformanceRecorder.sharingKey('first'), isNot(PerformanceRecorder.sharingKey('second')));
    bool allowed(bool share, String? token, String? current) =>
        PerformanceRecorder.canSend(optedIn: share, session: token, current: current);
    expect(allowed(true, 'a', 'a'), isTrue);
    expect(allowed(false, 'a', 'a'), isFalse);
    expect(allowed(true, 'a', 'b'), isFalse);
    expect(allowed(true, 'a', null), isFalse);
    expect(allowed(true, null, null), isFalse);
  });
}
