import 'dart:async';

import 'package:destinova/mic_publication.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

class _Track extends Fake implements LocalAudioTrack {
  final actions = <String>[];
  @override
  Future<void> disable() async => actions.add('disable');
  @override
  Future<void> enable() async => actions.add('enable');
  @override
  Future<bool> stop() async {
    actions.add('stop');
    return true;
  }

  @override
  Future<bool> dispose() async {
    actions.add('dispose');
    return true;
  }
}

class _Publication extends Fake
    implements LocalTrackPublication<LocalAudioTrack> {
  _Publication(this.track);
  @override
  final _Track track;
  @override
  String get sid => 'mic';
  @override
  bool muted = false;
  @override
  Future<void> mute({bool stopOnMute = true}) async {
    if (muted) return;
    muted = true;
    track.actions.add(stopOnMute ? 'close' : 'standby');
  }
}

class _Local extends Fake implements LocalParticipant {
  _Local(this.mic);
  final _Publication mic;
  final publishing = Completer<void>();
  final ready = Completer<void>();
  @override
  Future<LocalTrackPublication<LocalAudioTrack>> publishAudioTrack(
    LocalAudioTrack track, {
    AudioPublishOptions? publishOptions,
  }) async {
    expect(track, same(mic.track));
    mic.track.actions.add('publish');
    publishing.complete();
    await ready.future;
    return mic;
  }

  @override
  Future<void> removePublishedTrack(
    String trackSid, {
    bool notify = true,
  }) async {
    expect(trackSid, mic.sid);
    mic.track.actions.add('unpublish');
    await mic.track.stop();
  }

  @override
  LocalTrackPublication getTrackPublicationBySource(TrackSource source) {
    expect(source, TrackSource.microphone);
    return mic;
  }

  @override
  Future<LocalTrackPublication> setMicrophoneEnabled(
    bool enabled, {
    AudioCaptureOptions? audioCaptureOptions,
  }) async {
    expect(enabled, isFalse);
    await mic.mute();
    return mic;
  }
}

void main() {
  late _Track track;
  late _Local local;
  late MicTarget target;
  setUp(() {
    track = _Track();
    local = _Local(_Publication(track));
    target = MicTarget.live;
  });

  Future<void> publish({bool guarded = true}) => publishMicrophone(
    local: local,
    track: track,
    target: () => target,
    guarded: guarded,
    unsilence: () => track.actions.add('delayed'),
  );

  test(
    'leaving before negotiation releases the device and never publishes',
    () async {
      target = MicTarget.closed;
      await publish();
      expect(track.actions, ['disable', 'stop', 'dispose']);
    },
  );

  test('muting or leaving while connecting releases capture without enabling the track', () async {
    final work = publish();
    await local.publishing.future;
    target = MicTarget.closed;
    local.ready.complete();
    await work;
    expect(track.actions, ['disable', 'publish', 'unpublish', 'stop']);
  });

  test(
    'releasing the talk key keeps silent standby, then muting closes capture',
    () async {
      final work = publish();
      await local.publishing.future;
      target = MicTarget.standby;
      local.ready.complete();
      await work;
      expect(track.actions, ['disable', 'publish', 'standby']);
      await closeMicrophone(local, stopped: false);
      expect(track.actions, [
        'disable',
        'publish',
        'standby',
        'unpublish',
        'stop',
      ]);
    },
  );

  test('pressing the talk key while connecting opens a guarded track with no extra delay', () async {
    target = MicTarget.standby;
    final work = publish();
    await local.publishing.future;
    target = MicTarget.live;
    local.ready.complete();
    await work;
    expect(track.actions, ['disable', 'publish', 'enable']);
    await closeMicrophone(local, stopped: false);
    await closeMicrophone(local, stopped: true);
    expect(track.actions, ['disable', 'publish', 'enable', 'close']);
  });

  test(
    'without a native or browser guard the mic waits for the startup timer',
    () async {
      local.ready.complete();
      await publish(guarded: false);
      expect(track.actions, ['disable', 'publish', 'delayed']);
    },
  );

  test('an unguarded push-to-talk track starts warming up on silent standby', () async {
    target = MicTarget.standby;
    local.ready.complete();
    await publish(guarded: false);
    expect(track.actions, ['disable', 'publish', 'standby', 'delayed']);
    expect(local.mic.muted, isTrue);
  });
}
