// An iPhone doesn't always say that it's back in the app: then the first touch counts, for the cameras too.
//
// (On its own: what notices that the app is out of sight is started once, and differs between phones and Windows)
import 'package:destinova/memory_trim.dart';
import 'package:destinova/ui/camera.dart';
import 'package:destinova/ui/window_active.dart' show watchWindowActive;
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show TrackSource, VideoTrack;
import 'package:material_ui/material_ui.dart';

import 'fake_call.dart';

void main() {
  testWidgets('an iPhone that never said it is back shows them from the first touch', (tester) async {
    final call = FakeCall.inWidgets(tester)..mockChannels();
    final ann = call.people['ann'] = FakePerson('ann', sends: {TrackSource.microphone, TrackSource.camera});
    final camera = ann.track(TrackSource.camera);
    watchWindowActive();
    MemoryTrim.start();
    call.start();
    await call.join();
    final track = call.room.remoteParticipants['ann']!.getTrackPublicationBySource(TrackSource.camera)!.track! as VideoTrack;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: CameraPicture(track))));
    await tester.pump(const Duration(seconds: 3));
    expect(call.wanted(camera), isTrue);

    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 19));
    expect(call.wanted(camera), isTrue);
    await tester.pump(const Duration(seconds: 4));
    expect(call.wanted(camera), isFalse);
    expect(MemoryTrim.hidden.value, isTrue);

    await tester.tapAt(const Offset(200, 200));
    expect(MemoryTrim.hidden.value, isTrue, reason: 'nothing said that the app is back');
    expect(call.wanted(camera), isTrue);

    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 3));
    expect(call.wanted(camera), isTrue);
    await call.stop();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
