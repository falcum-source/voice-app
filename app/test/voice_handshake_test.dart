// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:destinova/voice_join.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show Room;
import 'package:livekit_client/src/internal/events.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('handshake recording stops before reconnects and never includes socket data', () async {
    final room = Room();
    addTearDown(room.dispose);
    final events = <String>[];
    expect(VoiceJoin(null).observeHandshake(room), isNull);
    final stop = VoiceJoin(events.add).observeHandshake(room)!;
    final signal = room.engine.signalClient.events;
    signal.emit(const SignalConnectingEvent());
    signal.emit(const SignalConnectedEvent());
    await Future<void>.delayed(Duration.zero);
    stop();
    signal.emit(const SignalConnectingEvent());
    await Future<void>.delayed(Duration.zero);
    expect(events.map((e) => e.split(' ms: ').last), ['opening signalling socket', 'signalling socket connected']);
  });
}
