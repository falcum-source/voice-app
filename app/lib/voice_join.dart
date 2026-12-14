// LiveKit exposes individual signalling phases only through its engine.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart'
    show Room, LiveKitException, ConnectException, ConnectionErrorReason, MediaConnectException, NegotiationError;
import 'package:livekit_client/src/internal/events.dart';

import 'api.dart';

/// One attempt. A recording only receives fixed phase labels and elapsed time.
/// The request can finish before the audio engine, even on a failed join.
class VoiceJoin {
  VoiceJoin(this._record) {
    if (_record != null) _clock.start();
  }

  /// DM pass requests ring other users and must wait for setup as before.
  Future<VoicePass> Function() prepare(Future<VoicePass> Function() request, {required bool overlapStartup}) {
    Future<VoicePass>? pending;
    Future<VoicePass> take() => pending ??= _load(request);
    // Cancellation during startup can leave nobody awaiting this future.
    // ignore handles that case without hiding errors from take().
    if (overlapStartup) take().ignore();
    return take;
  }

  final void Function(String)? _record;
  final _clock = Stopwatch();
  bool _subscribed = false;

  void mark(String phase) => _record?.call('Voice join +${_clock.elapsedMilliseconds} ms: $phase');

  static bool retryWithStandard(LiveKitException error, {required bool single}) {
    if (error is ConnectException) return error.reason == ConnectionErrorReason.Timeout;
    return single && (error is MediaConnectException || error is NegotiationError);
  }

  /// Keep URLs, tokens, participant IDs and candidate addresses out of reports.
  /// Only observe the initial handshake, never later renegotiations.
  void Function()? observeHandshake(Room room) {
    if (_record == null) return null;
    final engine = room.engine;
    final seen = <String>{};
    Timer? timer;
    var stopped = false;
    var reading = false;
    void once(String label) {
      if (!stopped && seen.add(label)) mark(label);
    }

    // WebRTC exposes DTLS separately only in transport stats. Sample the
    // primary peer briefly without queueing reads or holding up connect().
    Future<void> readTransport(rtc.RTCPeerConnection peer) async {
      if (reading) return;
      reading = true;
      try {
        final reports = await peer.getStats();
        if (stopped || engine.primary?.pc != peer) return;
        for (final report in reports) {
          if (report.type != 'transport') continue;
          final dtls = report.values['dtlsState'];
          if (const {'new', 'connecting', 'connected', 'failed', 'closed'}.contains(dtls)) {
            once('primary DTLS $dtls (sampled)');
          }
          if (report.values['selectedCandidatePairId'] is String) once('primary ICE pair selected (sampled)');
        }
      } catch (_) {
        // Stats can be unavailable during setup and teardown.
      } finally {
        reading = false;
      }
    }

    // Read cached states without replacing LiveKit's callbacks.
    void sample() {
      if (stopped) return;
      void inspect(String role, rtc.RTCPeerConnection? pc) {
        if (pc == null) return;
        final gathering = pc.iceGatheringState;
        final ice = pc.iceConnectionState;
        if (gathering != null) once('$role ICE gathering ${gathering.name.replaceFirst('RTCIceGatheringState', '')}');
        if (ice != null) once('$role ICE ${ice.name.replaceFirst('RTCIceConnectionState', '')}');
      }
      inspect('publisher', engine.publisher?.pc);
      inspect('subscriber', engine.subscriber?.pc);
    }

    final signal = engine.signalClient.createListener()
      ..on<SignalConnectingEvent>((_) {
        timer?.cancel();
        seen.clear();
        mark('opening signalling socket');
      })
      ..on<SignalConnectedEvent>((_) => mark('signalling socket connected'))
      ..on<SignalJoinResponseEvent>((_) => mark('join response received'))
      ..on<SignalOfferEvent>((_) => mark('media offer received'))
      ..on<SignalAnswerEvent>((_) => mark('media answer received'))
      ..on<SignalTrickleEvent>((event) => once('first remote ICE candidate for ${event.target.name}'));
    final listener = engine.createListener()
      ..on<EngineJoinResponseEvent>((_) {
        if (stopped) return;
        mark('peer connections created');
        final primary = engine.primary == engine.publisher ? 'publisher' : 'subscriber';
        mark(engine.subscriber == null ? 'single peer connection' : 'dual peer connections, primary $primary');
        sample();
        timer?.cancel();
        timer = Timer.periodic(const Duration(milliseconds: 25), (tick) {
          sample();
          final pc = engine.primary?.pc;
          if (pc != null && tick.tick % 6 == 0) unawaited(readTransport(pc));
          if (tick.tick >= 80) tick.cancel();
        });
      })
      ..on<EnginePeerStateUpdatedEvent>((event) {
        sample();
        final role = event is EnginePublisherPeerStateUpdatedEvent ? 'publisher' : 'subscriber';
        final state = event.state.name.replaceFirst('RTCPeerConnectionState', '');
        once('$role peer $state${event.isPrimary ? ' (primary)' : ''}');
        // A short DTLS handshake may fall entirely between stats reads.
        // The aggregate connected state is an upper bound on completion.
        if (event.isPrimary && event.state == rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          once('primary ICE and DTLS ready (peer connected)');
        }
      });
    return () {
      stopped = true;
      timer?.cancel();
      unawaited(signal.dispose());
      unawaited(listener.dispose());
    };
  }

  Future<VoicePass> _load(Future<VoicePass> Function() request) async {
    mark('requesting pass');
    try {
      final result = await request();
      mark('pass ready');
      return result;
    } catch (_) {
      mark('pass failed');
      rethrow;
    }
  }

  void remoteMicrophone() {
    if (_subscribed) return;
    _subscribed = true;
    mark('first remote microphone subscribed');
  }
}
