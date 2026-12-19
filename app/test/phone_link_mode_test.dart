import 'package:destinova/api.dart' show Api;
import 'package:destinova/features.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/phone_link.dart';
import 'package:destinova/state.dart' show AppState;
import 'package:destinova/ui/phone_link_view.dart';
import 'package:destinova/voice.dart' show VoiceController;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('Connect to PC is available on the supported platforms in live builds', () {
    final previous = debugDefaultTargetPlatformOverride;
    try {
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        expect(PhoneLink.canSend, !kIsWeb && platform == TargetPlatform.iOS);
        expect(PhoneLink.canShow, !kIsWeb && platform == TargetPlatform.windows);
      }
    } finally {
      debugDefaultTargetPlatformOverride = previous;
    }
  });

  testWidgets('mirror toolbar saves a replay without stopping the recording', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final link = PhoneLink.instance..state = 'connected';
    const channel = MethodChannel('destinova/desktop');
    final actions = <String>[];
    var recording = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'mirrorControls');
      final action = call.arguments['action'] as String;
      actions.add(action);
      if (action == 'record') recording = !recording;
      return recording ? '1' : '0';
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      Features.clear();
      link.state = 'off';
      link.playbackVolume = 1;
    });
    await tester.pumpWidget(AppScope(state: _State(), child: const MaterialApp(home: PhoneLinkScreen())));
    await tester.pump();
    expect(actions, isEmpty);
    Features.take(['mirror-recorder']);
    await tester.pump();
    await tester.tap(find.byTooltip('Start recording'));
    await tester.pump();
    await tester.tap(find.byTooltip('Save replay (last 30 seconds)'));
    await tester.pump();
    expect(find.byTooltip('Stop and save recording'), findsOneWidget);
    await tester.tap(find.byTooltip('Playback volume'));
    await tester.pump();
    await tester.tap(find.byType(Slider));
    await tester.pump();
    expect(link.playbackVolume, closeTo(.5, .05));
    await tester.tap(find.byTooltip('Stop and save recording'));
    await tester.pump();
    link.state = 'off';
    await tester.pumpWidget(const SizedBox());
    expect(actions, ['open', 'record', 'save', 'record', 'close']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('audio only disables video and the mode stays locked during a broadcast', (tester) async {
    final link = PhoneLink.instance;
    addTearDown(() {
      link.state = 'off';
      link.mode = PhoneLinkMode.both;
    });
    final state = _State();
    Widget page() => AppScope(
      state: state,
      child: const MaterialApp(home: PhoneLinkScreen()),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(link.mode.flags, {'screen': true, 'sound': true});
    await tester.tap(find.text('Screen only'));
    await tester.pump();
    expect(link.mode.flags, {'screen': true, 'sound': false});
    await tester.tap(find.text('Audio only'));
    await tester.pump();
    expect(link.mode.flags, {'screen': false, 'sound': true});
    expect(find.textContaining('Only app audio'), findsOneWidget);

    link.state = 'connected';
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Disconnect to change what you send.'), findsOneWidget);
    await tester.tap(find.text('Screen and audio'));
    await tester.pump();
    expect(link.mode, PhoneLinkMode.audioOnly);
    link.state = 'off';
    await tester.pumpWidget(const SizedBox());
  });
}

class _State extends Fake with ChangeNotifier implements AppState {
  @override
  final voice = _Voice();
  @override
  final api = _Api();
}

class _Voice extends Fake with ChangeNotifier implements VoiceController {}

class _Api extends Fake implements Api {
  @override
  Future<Map<String, dynamic>> phoneLink(
    String kind,
    String name, {
    List<Map<String, Object?>> send = const [],
  }) async => {};

  @override
  Future<void> phoneLinkLeft() async {}
}
