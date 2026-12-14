// LiveKit exposes individual signalling phases only through its engine.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:livekit_client/livekit_client.dart' show Room;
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

  /// Keep URLs, tokens, participant IDs and candidate addresses out of reports.
  /// Only observe the initial handshake, never later renegotiations.
  void Function()? observeHandshake(Room room) {
    if (_record == null) return null;
    final signal = room.engine.signalClient.createListener()
      ..on<SignalConnectingEvent>((_) => mark('opening signalling socket'))
      ..on<SignalConnectedEvent>((_) => mark('signalling socket connected'))
      ..on<SignalJoinResponseEvent>((_) => mark('join response received'))
      ..on<SignalOfferEvent>((_) => mark('media offer received'))
      ..on<SignalAnswerEvent>((_) => mark('media answer received'));
    final engine = room.engine.createListener()..on<EngineJoinResponseEvent>((_) => mark('peer connections created'));
    return () {
      unawaited(signal.dispose());
      unawaited(engine.dispose());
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
