import 'package:destinova/voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('high motion preserves the lower presets and respects room and congestion limits', () {
    expect(ScreenQuality.p720fps30.screenRate(true), 3000);
    expect(ScreenQuality.p1080fps60.screenRate(false), 12000);
    expect(ScreenQuality.p1440fps60.screenRate(false), 16000);
    expect(ScreenLimit.none.capKbps(ScreenQuality.p1080fps60.screenRate(true)), 20000);
    expect(ScreenLimit.none.capKbps(ScreenQuality.p1440fps60.screenRate(true)), 30000);
    expect(ScreenLimit.forStreams(2).capKbps(30000), 10000);
    expect(ScreenLimit.p720fps60.capKbps(20000), 5000);
    expect(ScreenLimit.p720fps30.capKbps(2000), 2000);
  });

  test('one stream may be 1440p; 2–3 go to 1080p 60, 4–10 to 720p 60, more to 720p 30', () {
    expect(ScreenLimit.forStreams(0), ScreenLimit.none);
    expect(ScreenLimit.forStreams(1), ScreenLimit.none);
    expect(ScreenLimit.forStreams(2), ScreenLimit.p1080fps60);
    expect(ScreenLimit.forStreams(3), ScreenLimit.p1080fps60);
    expect(ScreenLimit.forStreams(4), ScreenLimit.p720fps60);
    expect(ScreenLimit.forStreams(10), ScreenLimit.p720fps60);
    expect(ScreenLimit.forStreams(11), ScreenLimit.p720fps30);
  });

  test('a limit lowers only what is above it', () {
    expect(ScreenLimit.p1080fps60.lowers(1440, 60), isTrue);
    expect(ScreenLimit.p1080fps60.lowers(1080, 60), isFalse);
    expect(ScreenLimit.p720fps60.lowers(720, 30), isFalse);
    expect(ScreenLimit.p720fps30.lowers(720, 60), isTrue);
    expect(ScreenLimit.none.lowers(1440, 60), isFalse);
  });
}
