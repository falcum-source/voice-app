// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:destinova/voice_join.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart'
    show Room, ConnectException, ConnectionErrorReason, MediaConnectException, NegotiationError;
import 'package:livekit_client/src/core/transport.dart' show Transport;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart' show JoinResponse;
import 'package:livekit_client/src/internal/events.dart';

class _Transport extends Fake implements Transport {
  @override
  final _Peer pc = _Peer();
}

class _Peer extends Fake implements rtc.RTCPeerConnection {
  @override
  rtc.RTCIceGatheringState get iceGatheringState => rtc.RTCIceGatheringState.RTCIceGatheringStateComplete;
  @override
  rtc.RTCIceConnectionState iceConnectionState = rtc.RTCIceConnectionState.RTCIceConnectionStateChecking;
  int reads = 0;
  @override
  Future<List<rtc.StatsReport>> getStats([rtc.MediaStreamTrack? track]) async {
    reads++;
    return [
      rtc.StatsReport('secret', 'transport', 0, {'dtlsState': 'connecting', 'selectedCandidatePairId': 'secret'}),
      rtc.StatsReport('secret', 'transport', 0, {'dtlsState': 'secret'}),
    ];
  }
}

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

  test('only the transport trial adds a media retry, never retry a refused pass', () {
    for (final single in [true, false]) {
      expect(VoiceJoin.retryWithStandard(MediaConnectException(), single: single), single);
      expect(VoiceJoin.retryWithStandard(NegotiationError(), single: single), single);
      for (final reason in ConnectionErrorReason.values) {
        expect(VoiceJoin.retryWithStandard(ConnectException('', reason: reason), single: single),
            reason == ConnectionErrorReason.Timeout);
      }
    }
  });

  testWidgets('recording separates ICE and DTLS, redacts transport data and stops polling', (tester) async {
    final room = Room();
    addTearDown(room.dispose);
    final engine = room.engine;
    final publisher = _Transport();
    engine.publisher = publisher;
    final events = <String>[];
    final stop = VoiceJoin(events.add).observeHandshake(room)!;
    try {
      engine.events.emit(EngineJoinResponseEvent(response: JoinResponse()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      publisher.pc.iceConnectionState = rtc.RTCIceConnectionState.RTCIceConnectionStateConnected;
      engine.events.emit(const EnginePublisherPeerStateUpdatedEvent(
        state: rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected,
        isPrimary: true,
      ));
      await tester.pump();
      expect(events.join(), contains('single peer connection'));
      expect(events.join(), contains('publisher ICE Checking'));
      expect(events.join(), contains('publisher ICE Connected'));
      expect(events.join(), contains('publisher peer Connected (primary)'));
      expect(events.join(), contains('primary ICE and DTLS ready (peer connected)'));
      expect(events.where((e) => e.contains('DTLS connecting')), hasLength(1));
      expect(events.join(), isNot(contains('secret')));
      expect(publisher.pc.reads, 2);
    } finally {
      stop();
      engine.publisher = null;
    }
    await tester.pump(const Duration(seconds: 3));
    expect(publisher.pc.reads, 2);
  });
}
