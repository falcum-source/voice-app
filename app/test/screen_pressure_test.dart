import 'package:destinova/voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const poor = StreamHealth(level: StreamLevel.poor, targetFps: 60, heldBack: 'upload');
  const cpu = StreamHealth(level: StreamLevel.poor, targetFps: 60, heldBack: 'computer');
  const still = StreamHealth(level: StreamLevel.poor, targetFps: 60, fps: 1);
  const good = StreamHealth(level: StreamLevel.good, targetFps: 60);
  const idle = StreamHealth(level: StreamLevel.waiting, targetFps: 60);

  test('Android drops to 720p before slowing motion and respects the room and network when it cools', () {
    final pressure = ScreenPressure();
    expect(pressure.cap(ScreenLimit.none, androidHeat: 1), ScreenLimit.p720fps30);
    expect(pressure.cap(ScreenLimit.p720fps30, androidHeat: 2), ScreenLimit.p720fps30);
    expect(pressure.cap(ScreenLimit.p1080fps60, androidHeat: 0), ScreenLimit.p1080fps60);
    for (final second in [0, 5, 10]) {
      pressure.sample(Duration(seconds: second), cpu, 1080);
    }
    expect(pressure.cap(ScreenLimit.none, androidHeat: 3), ScreenLimit.p720fps30);
    expect(pressure.cap(ScreenLimit.none, androidHeat: 0), ScreenLimit.p720fps60);
  });

  test('temporary screen cap waits for sustained pressure and relaxes more slowly', () {
    final pressure = ScreenPressure();
    void sample(int at, StreamHealth health) => pressure.sample(Duration(seconds: at), health, 1080);
    sample(0, poor);
    sample(1, poor);
    sample(2, poor);
    sample(5, poor);
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.none);
    sample(10, poor);
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.p720fps60);
    expect(pressure.cap(ScreenLimit.p720fps30), ScreenLimit.p720fps30);
    for (final at in [15, 20, 25, 30]) {
      sample(at, good);
    }
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.p720fps60);
    sample(35, good);
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.none);
  });

  test('static content, idle viewers and long gaps break a pressure streak', () {
    final pressure = ScreenPressure();
    void sample(int at, StreamHealth health) => pressure.sample(Duration(seconds: at), health, 1440);
    sample(0, cpu);
    sample(5, cpu);
    sample(10, still);
    sample(15, cpu);
    sample(20, cpu);
    sample(25, idle);
    sample(30, cpu);
    sample(35, cpu);
    sample(60, cpu);
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.none);
    sample(65, cpu);
    sample(70, cpu);
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.p1080fps60);
    pressure.reset();
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.none);
  });
}
