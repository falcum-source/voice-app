import 'package:destinova/voice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

void main() {
  test('signal and media recovery restore only the active room', () async {
    final events = EventsEmitter<RoomEvent>();
    final listener = EventsListener<RoomEvent>(events);
    addTearDown(events.dispose);
    addTearDown(listener.dispose);
    var current = true;
    var leaveOnRecovery = false;
    var restored = 0;
    final changes = <bool>[];
    listener.watchVoiceRecovery(
      current: () => current,
      changed: (value) {
        changes.add(value);
        if (!value && leaveOnRecovery) current = false;
      },
      restore: () => restored++,
    );
    for (final start in [
      const RoomResumingEvent(),
      const RoomReconnectingEvent(),
    ]) {
      events.streamCtrl.add(start);
      events.streamCtrl.add(const RoomReconnectedEvent());
    }
    await Future<void>.delayed(Duration.zero);
    expect(changes, [true, false, true, false]);
    expect(restored, 2);
    leaveOnRecovery = true;
    events.streamCtrl.add(const RoomReconnectingEvent());
    events.streamCtrl.add(const RoomReconnectedEvent());
    events.streamCtrl.add(const RoomResumingEvent());
    events.streamCtrl.add(const RoomReconnectedEvent());
    await Future<void>.delayed(Duration.zero);
    expect(changes, [true, false, true, false, true, false]);
    expect(restored, 2);
  });
}
