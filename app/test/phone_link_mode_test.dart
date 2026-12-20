import 'dart:async';

import 'package:destinova/phone_usb.dart';
import 'package:destinova/api.dart' show Api;
import 'package:destinova/features.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/phone_link.dart';
import 'package:destinova/state.dart' show AppState;
import 'package:destinova/ui/phone_link_view.dart';
import 'package:destinova/voice.dart' show VoiceController;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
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

  testWidgets('USB presence, account discovery and a broadcast are distinct', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final link = PhoneLink.instance;
    var status = CableStatus.ready;
    final setup = CableSetup(() async => status, () async => throw StateError('unexpected install'));
    Widget page() => MaterialApp(home: Scaffold(body: PhoneConnectionPanel(link: link, setup: setup)));
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      link.devices = const [];
      link.state = 'off';
      link.discoveryFailed = false;
    });
    await tester.pumpWidget(page());
    await tester.pump();
    expect(find.text('Waiting for your phone'), findsOneWidget);
    status = CableStatus.detected;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('iPhone or iPad detected over USB'), findsOneWidget);
    expect(find.text('Waiting for your phone'), findsNothing);
    expect(find.textContaining('Start Broadcast'), findsOneWidget);
    expect(link.state, 'off');

    link.devices = const [LinkDevice('phone123', 'phone', 'iPad')];
    await tester.pumpWidget(page());
    expect(find.text('iPad · Ready to share'), findsOneWidget);
    link.state = 'connecting';
    await tester.pumpWidget(page());
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('iPad · Ready to share'), findsNothing);
    link.state = 'off';
    link.devices = const [];
    link.discoveryFailed = true;
    status = CableStatus.ready;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('iPhone or iPad detected over USB'), findsNothing);
    expect(find.textContaining('Retrying'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Connect during discovery sends the offer without another timer tick', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final api = _PendingApi();
    final link = PhoneLink.instance;
    const channel = MethodChannel('destinova/stream');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel, (call) async => call.method == 'linkStart' ? 'armed' : null,
    );
    link.open(api);
    try {
      await tester.runAsync(() => link.connect(const LinkDevice('desktop1', 'pc', 'Desk')));
      expect(link.state, 'starting');
      expect(api.sent, isEmpty);
      api.first.complete({});
      await tester.pump();
      expect(api.sent.single['to'], 'desktop1');
      expect((api.sent.single['message'] as Map)['type'], 'offer');
    } finally {
      await link.disconnect();
      link.close();
      link.other = null;
      debugDefaultTargetPlatformOverride = null;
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
    await tester.pumpWidget(
      AppScope(
        state: _State(),
        child: const MaterialApp(home: PhoneLinkScreen()),
      ),
    );
    await tester.pump();
    expect(actions, isEmpty);
    Features.take(['mirror-recorder']);
    await tester.pump();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final dock = find.byKey(const ValueKey('mirror-dock'));
    double opacity() => tester.widget<AnimatedOpacity>(dock).opacity;
    expect(opacity(), 0);
    await mouse.addPointer(location: const Offset(120, 100));
    await mouse.moveTo(const Offset(150, 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(opacity(), 1);
    expect(find.text('Your stream'), findsOneWidget);
    final record = find.byKey(const ValueKey('Start recording'));
    expect(tester.getSize(record), const Size.square(58));
    await mouse.moveTo(tester.getCenter(record));
    await tester.pump(const Duration(milliseconds: 1600));
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(record.hitTestable(), findsNothing);
    await mouse.moveTo(const Offset(300, 240));
    await tester.pump();
    expect(opacity(), 1);
    await mouse.moveTo(const Offset(-1, -1));
    await tester.pump();
    expect(opacity(), 0);
    await mouse.moveTo(const Offset(200, 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(record);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('Save replay (last 30 seconds)')));
    await tester.pump();
    expect(find.byKey(const ValueKey('Stop and save recording')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('Playback volume')));
    await tester.pump();
    await tester.tap(find.byType(Slider));
    await tester.pump();
    expect(link.playbackVolume, closeTo(.5, .05));
    await tester.tap(find.byKey(const ValueKey('Stop and save recording')));
    await tester.pump();
    link.state = 'off';
    await tester.pumpWidget(const SizedBox());
    await mouse.removePointer();
    actions.removeWhere((action) => action == 'status');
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

class _PendingApi extends _Api {
  final first = Completer<Map<String, dynamic>>();
  final sent = <Map<String, Object?>>[];

  @override
  Future<Map<String, dynamic>> phoneLink(
    String kind,
    String name, {
    List<Map<String, Object?>> send = const [],
  }) async {
    sent.addAll(send);
    if (!first.isCompleted) return first.future;
    return {};
  }
}
