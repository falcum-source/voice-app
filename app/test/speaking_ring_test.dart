import 'package:destinova/api.dart';
import 'package:destinova/desktop.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart' show UserBar;
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/voice_view.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Voice extends VoiceController {
  final talking = <String>{};

  void speak(String id, bool yes) {
    yes ? talking.add(id) : talking.remove(id);
    speakers.ping();
  }

  @override
  bool get youSpeaking => talking.contains('me');
  @override
  bool speakingNow(String id) => talking.contains(id);
  @override
  List<VoiceMember> get members => [
    for (final id in ['me', 'ann', 'bob'])
      VoiceMember(id: id, name: id, speaking: speakingNow(id), muted: false, isYou: id == 'me'),
  ];
}

class _State extends AppState {
  _State(super.prefs, super.api);

  final _voice = _Voice();
  @override
  _Voice get voice => _voice;
}

/// Frames drawn, at 60 a second, until nothing asks for one any more for [quiet].
Future<int> _frames(WidgetTester tester, {Duration quiet = const Duration(milliseconds: 600)}) async {
  var frames = 0;
  for (var still = Duration.zero; still < quiet;) {
    const step = Duration(microseconds: 16667);
    if (SchedulerBinding.instance.hasScheduledFrame) {
      frames++;
      still = Duration.zero;
      await tester.pump(step);
    } else {
      still += step;
      await tester.binding.delayed(step);
    }
  }
  return frames;
}

void main() {
  const both = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android});

  Future<_State> open(WidgetTester tester, Widget Function(_State state) page) async {
    for (final name in ['FlutterWebRTC.Method', 'destinova/mic', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final state = _State(
      await SharedPreferences.getInstance(),
      Api('https://test.invalid', token: 'test'),
    )..user = User('me', 'me');
    addTearDown(state.dispose);
    await http.runWithClient(() async {
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: Scaffold(body: page(state))),
      ));
    }, () => MockClient((_) async => http.Response('{}', 404)));
    await tester.pump(const Duration(seconds: 1));
    return state;
  }

  testWidgets("a tile's ring is done when its own fade is", (tester) async {
    final state = await open(tester, (state) => VoiceView(state, showHeader: false));
    Color ring() => ((tester.widget<Material>(
      find.descendant(of: find.byType(SpeakingFade), matching: find.byType(Material)).at(1),
    ).shape!) as RoundedRectangleBorder).side.color;
    await _frames(tester);
    state.voice.speak('ann', true);
    final start = await _frames(tester);
    expect(ring(), speakingGreen);
    state.voice.speak('ann', false);
    final stop = await _frames(tester);
    expect(ring().a, 0);
    // On a computer the 220 and 450 ms of [SpeakingFade], and none after it; on a phone the ring changes at once.
    final phone = defaultTargetPlatform == TargetPlatform.android;
    expect(start, phone ? 1 : inInclusiveRange(13, 16));
    expect(stop, phone ? 1 : inInclusiveRange(27, 29));
  }, variant: both);

  testWidgets('behind a game the rings change in one frame, and are right', (tester) async {
    final state = await open(
      tester,
      (state) => Column(children: [Expanded(child: VoiceView(state, showHeader: false)), UserBar(state)]),
    );
    addTearDown(() => Desktop.covered.value = false);
    Iterable<bool> rings() => tester.widgetList<Avatar>(find.byType(Avatar)).map((a) => a.speaking);
    // The people in the call, then your own picture in your bar.
    expect(rings(), [false, false, false, false]);
    final pictures = tester.stateList(find.byType(PlayGifsOnHover)).toList();
    await _frames(tester);
    Desktop.covered.value = true;
    await _frames(tester);
    var frames = 0;
    for (final (id, on, lit) in [
      ('ann', true, [false, true, false, false]),
      ('me', true, [true, true, false, true]),
      ('ann', false, [true, false, false, true]),
      ('me', false, [false, false, false, false]),
    ]) {
      state.voice.speak(id, on);
      frames += await _frames(tester);
      expect(rings(), lit);
    }
    expect(frames, 4);
    expect(tester.stateList(find.byType(PlayGifsOnHover)), pictures, reason: 'the pictures inside are kept');

    // Seen again: it fades as before.
    Desktop.covered.value = false;
    await _frames(tester);
    state.voice.speak('ann', true);
    expect(await _frames(tester), inInclusiveRange(13, 16));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
