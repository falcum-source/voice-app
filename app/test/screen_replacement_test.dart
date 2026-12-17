import 'package:destinova/ui/pc_pip.dart';
import 'package:destinova/ui/screen_share.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show VideoTrack;
import 'package:material_ui/material_ui.dart';

class _Track extends Fake implements VideoTrack {}

class _Call extends Fake with ChangeNotifier implements VoiceController {
  @override
  bool connected = true;
  @override
  final screens = <SharedScreen>[];
  bool watching = true;
  @override
  bool isWatching(String id) => watching && id == 'chosen';
  void update() => notifyListeners();
}

void main() {
  testWidgets('a stream ending during PiP entry restores the normal Windows window', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('window_manager');
    final onTop = <bool>[];
    final widths = <double>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'getBounds':
          return {'x': 70.0, 'y': 80.0, 'width': 1210.0, 'height': 756.0};
        case 'isMaximized':
          return false;
        case 'setBounds':
          widths.add(call.arguments['width'] as double);
          if (widths.length == 1) await PcPip.leave();
        case 'setAlwaysOnTop':
          onTop.add(call.arguments['isAlwaysOnTop'] as bool);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await PcPip.enter();
    expect(PcPip.on.value, isFalse);
    expect(onTop, [true, false]);
    expect(widths, [480, 1210]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('full screen follows a replacement, releases hidden video and closes only its own route', (tester) async {
    final voice = _Call();
    final visible = ValueNotifier(true);
    final nav = GlobalKey<NavigatorState>();
    SharedScreen share(String id, String label) => SharedScreen(id: id, name: label, track: _Track(), isYou: false);
    voice.screens.addAll([share('other', 'Other'), share('chosen', 'AV1')]);
    var builds = 0;
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: const Text('Call')));
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (_, on, child) => TickerMode(enabled: on, child: child!),
          child: WatchedScreenPage(
            voice: voice,
            userId: 'chosen',
            builder: (s) {
              builds++;
              return Text(s.name);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('AV1'), findsOneWidget);
    final initial = builds;
    voice.update();
    await tester.pump();
    expect(builds, initial);
    voice.screens.removeLast();
    voice.update();
    await tester.pump();
    expect(find.text('AV1'), findsNothing);
    expect(find.text('Other'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    voice.screens.insert(0, share('chosen', 'VP8'));
    voice.update();
    await tester.pumpAndSettle();
    expect(find.text('VP8'), findsOneWidget);
    visible.value = false;
    await tester.pump();
    expect(find.text('VP8', skipOffstage: false), findsNothing);
    voice.screens[0] = share('chosen', 'AV1 again');
    voice.update();
    visible.value = true;
    await tester.pump();
    expect(find.text('AV1 again'), findsOneWidget);
    voice.watching = false;
    voice.update();
    voice.update();
    await tester.pumpAndSettle();
    expect(find.text('Call'), findsOneWidget);
    expect(nav.currentState!.canPop(), isFalse);
    voice.dispose();
    visible.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
