import 'package:flutter_test/flutter_test.dart';

extension ScreenRefreshes on WidgetTester {
  /// Lets [time] go by as on a screen that refreshes [hz] times a second: at each refresh the frame the app asked for is
  /// drawn, if it did. (A pump draws one frame, however long it is.) How many were drawn.
  Future<int> refresh(Duration time, {int hz = 60}) async {
    var frames = 0, passed = 0;
    for (var i = 1; i <= time.inMicroseconds * hz ~/ Duration.microsecondsPerSecond; i++) {
      final at = i * Duration.microsecondsPerSecond ~/ hz;
      await binding.delayed(Duration(microseconds: at - passed));
      passed = at;
      if (!binding.hasScheduledFrame) continue;
      frames++;
      await pump();
    }
    return frames;
  }
}
