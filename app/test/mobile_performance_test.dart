import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/device_heat.dart';
import 'package:destinova/main.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/custom_emoji.dart';
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:destinova/voice.dart';
import 'package:destinova/ui/small_picture.dart';
import 'package:destinova/ui/swipe_back.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/voice_view.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screen_refreshes.dart';

class _PreviewApi extends Api {
  _PreviewApi() : super('http://localhost:1');
  @override
  Future<Uint8List?> linkImage(String path) async => img.encodePng(img.Image(width: 600, height: 300));
}

class _Voice extends Fake implements VoiceController {
  @override
  final speakers = SpeakersChanged();
  String? talking;
  @override
  bool speakingNow(String id) => talking == id;
  bool muted = false;
  @override
  bool silent(String id) => muted;
}

void main() {
  const phones = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
  testWidgets('phone rings stay live with reduced motion and bridge pauses without ticking', (tester) async {
    final voice = _Voice();
    var builds = 0;
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: SpeakerBuilder(voice, 'me', (speaking) => SpeakingFade(
        speaking: speaking,
        builder: (_, t, _) {
          builds++;
          return SizedBox(key: ValueKey(t));
        },
      )),
    ));
    void speak(bool yes) {
      voice.talking = yes ? 'me' : null;
      voice.speakers.ping();
    }

    speak(true);
    await tester.pump();
    expect(find.byKey(const ValueKey(1.0)), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    speak(false);
    await tester.pump(const Duration(milliseconds: 300));
    speak(true);
    await tester.pump(const Duration(seconds: 1));
    expect(builds, 2);
    speak(false);
    await tester.pump(const Duration(milliseconds: 300));
    speak(false);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey(0.0)), findsOneWidget);
    expect(builds, 3);
    // Muted or the talk key let go: nothing to bridge, the ring ends at once, also in the middle of a pause.
    for (final paused in [false, true]) {
      speak(true);
      await tester.pump();
      expect(find.byKey(const ValueKey(1.0)), findsOneWidget);
      if (paused) speak(false);
      voice.muted = true;
      speak(false);
      await tester.pump();
      expect(find.byKey(const ValueKey(0.0)), findsOneWidget);
      voice.muted = false;
    }
    speak(true);
    await tester.pump();
    speak(false);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }, variant: phones);

  testWidgets('fast Android displays pace decorations without a frame at every refresh and back off under load', (tester) async {
    addTearDown(tester.view.display.resetRefreshRate);
    for (final (hz, rate) in [(90, 45), (120, 60), (144, 48)]) {
      tester.view.display.refreshRate = hz.toDouble();
      final clock = SlowClock(const Duration(seconds: 6), effect: true, displaySync: true);
      var frames = 0;
      void draw() => frames++;
      // How often it moved in a second, in as many frames.
      Future<int> second() async {
        frames = 0;
        final drawn = await tester.refresh(const Duration(seconds: 1), hz: hz);
        expect(drawn, closeTo(frames, 1), reason: '$hz Hz');
        return frames;
      }

      clock.addListener(draw);
      try {
        await tester.pump();
        expect(await second(), closeTo(rate, 1), reason: '$hz Hz');
        for (var i = 0; i < 24; i++) {
          EffectBudget.shared.record(i % 4 == 0 ? 13000 : 4000);
        }
        await tester.pump();
        expect(await second(), closeTo(30, 2), reason: '$hz Hz');
        for (var i = 0; i < 96; i++) {
          EffectBudget.shared.record(4000);
        }
        await tester.pump();
        expect(await second(), closeTo(rate, 1), reason: '$hz Hz');
      } finally {
        clock.removeListener(draw);
      }
      expect(await second(), 0);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('call effects use low-rate clocks, pause when hot and restore on leave', (tester) async {
    final role = SlowClock(const Duration(seconds: 4), effect: true);
    final decor = SlowClock(const Duration(seconds: 60), displaySync: true);
    final typing = SlowClock(const Duration(seconds: 1));
    var roleFrames = 0, decorFrames = 0, dots = 0;
    void name() => roleFrames++;
    void avatar() => decorFrames++;
    void tick() => dots++;
    addTearDown(() {
      role.removeListener(name);
      decor.removeListener(avatar);
      typing.removeListener(tick);
      DeviceHeat.call.stop();
      DeviceHeat.state.value = 0;
    });
    role.addListener(name);
    decor.addListener(avatar);
    typing.addListener(tick);
    // How often each moved in a second.
    Future<List<int>> second() async {
      await tester.pump();
      roleFrames = decorFrames = dots = 0;
      await tester.refresh(const Duration(seconds: 1));
      return [roleFrames, decorFrames, dots];
    }

    DeviceHeat.call.start();
    expect(await second(), [closeTo(15, 1), closeTo(15, 1), closeTo(30, 1)]);
    DeviceHeat.state.value = 1;
    expect(await second(), [closeTo(10, 1), closeTo(10, 1), closeTo(30, 1)]);
    DeviceHeat.state.value = 2;
    expect(await second(), [0, 0, closeTo(30, 1)]);
    DeviceHeat.state.value = 0;
    DeviceHeat.call.stop();
    expect(await second(), [closeTo(30, 1), greaterThan(30), closeTo(30, 1)]);
  }, variant: phones);

  testWidgets('warm calls pause decorative pictures without blocking chat previews', (tester) async {
    addTearDown(() {
      DeviceHeat.call.stop();
      DeviceHeat.state.value = 0;
    });
    final decorative = GlobalKey(), preview = GlobalKey();
    await tester.pumpWidget(Column(children: [
      WhileActive(decorative: true, child: SizedBox(key: decorative)),
      WhileActive(child: SizedBox(key: preview)),
    ]));
    bool playing(GlobalKey key) => TickerMode.valuesOf(key.currentContext!).enabled;
    DeviceHeat.call.start();
    DeviceHeat.state.value = 1;
    await tester.pump();
    expect(playing(decorative), isFalse);
    expect(playing(preview), isTrue);
    DeviceHeat.call.stop();
    await tester.pump();
    expect(playing(decorative), isTrue);
  }, variant: phones);

  testWidgets('only the changed speaker rebuilds and covered tiles catch up on return', (tester) async {
    final voice = _Voice();
    final builds = <String, int>{};
    Widget panel(bool visible) => TickerMode(enabled: visible, child: Column(children: [
      for (final id in ['a', 'b', 'c'])
        SpeakerBuilder(voice, id, (speaking) {
          builds[id] = (builds[id] ?? 0) + 1;
          return SizedBox(key: ValueKey('$id:$speaking'));
        }),
    ]));
    await tester.pumpWidget(panel(true));
    voice.talking = 'a';
    voice.speakers.ping();
    await tester.pump();
    expect(builds, {'a': 2, 'b': 1, 'c': 1});
    voice.speakers.ping();
    await tester.pump();
    expect(builds['a'], 2);
    await tester.pumpWidget(panel(false));
    builds.clear();
    voice.talking = 'b';
    voice.speakers.ping();
    await tester.pump();
    expect(builds, isEmpty);
    await tester.pumpWidget(panel(true));
    expect(find.byKey(const ValueKey('b:true')), findsOneWidget);
    expect(find.byKey(const ValueKey('a:false')), findsOneWidget);
  }, variant: phones);

  testWidgets('scroll pauses decorative clocks without pausing typing indicators', (tester) async {
    final decor = SlowClock(const Duration(seconds: 1), effect: true);
    final typing = SlowClock(const Duration(seconds: 1));
    var animated = 0, dots = 0;
    void move() => animated++;
    void tick() => dots++;
    decor.addListener(move);
    typing.addListener(tick);
    addTearDown(() {
      decor.removeListener(move);
      typing.removeListener(tick);
    });
    noteChatScrolled();
    await tester.refresh(const Duration(milliseconds: 200));
    expect(animated, 0);
    expect(dots, greaterThan(0));
    await tester.refresh(const Duration(milliseconds: 150));
    expect(animated, greaterThan(0));
  }, variant: phones);

  testWidgets('tapping the current voice room opens the call on a phone without rejoining', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'))
      ..user = User('me', 'me#0001');
    addTearDown(state.dispose);
    final room = VoiceRoom('lobby', 'Lobby', []);
    final group = Group(id: 'test', name: 'Test', isOwner: false, inviteCode: '', rooms: [room], members: [state.user!]);
    state.group = group;
    state.voice
      ..connecting = true
      ..roomId = room.id
      ..roomName = room.name
      ..groupId = group.id;
    final session = state.voice.shareSession;
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(),
      home: Scaffold(body: RoomsPanel(state, group, showHeader: false)))));
    await tester.pump();
    await tester.tap(find.text('Lobby'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(VoiceScreen), findsOneWidget);
    expect(state.voice.shareSession, session);
    await tester.pageBack();
    // The connecting indicator keeps animating while the call is open.
    for (var i = 0; i < 10 && find.byType(VoiceScreen).evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(VoiceScreen), findsNothing);
    expect(state.voice.roomId, room.id);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }, variant: phones);

  testWidgets('large member list keeps role order and builds nearby rows', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'))
      ..user = User('me', 'me#0001');
    final group = Group(id: 'test', name: 'Test', isOwner: false, inviteCode: '', rooms: [],
      ownerId: 'owner', roles: [Role('top', 'Top', 0), Role('lower', 'Lower', 0)],
      members: [
        User('member', 'Member', roleIds: ['lower', 'top']),
        User('owner', 'Owner', roleIds: ['top']),
        User('other', 'Other', roleIds: ['lower']),
        for (var i = 0; i < 1000; i++) User('id$i', 'Person$i', status: 'offline'),
      ]);
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(),
      home: Scaffold(body: MembersView(state, group, showHeader: false)))));
    expect(find.text('Top — 2'), findsOneWidget);
    expect(find.text('Lower — 1'), findsOneWidget);
    expect(find.text('Offline — 1000'), findsOneWidget);
    final names = tester.widgetList<Avatar>(find.byType(Avatar)).map((a) => a.name);
    expect(names.take(3), ['Owner', 'Member', 'Other']);
    expect(names.length, lessThan(50));
    expect(group.memberById('id999')?.username, 'Person999');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }, variant: phones);

  test('icon cache respects recency and ignores late downloads after a trim', () async {
    final cache = IconPictureCache(maxBytes: 10);
    final old = Completer<Uint8List?>();
    final loading = cache.load('a', () => old.future);
    cache.clear();
    var downloads = 0;
    Future<Uint8List?> fetch() async {
      downloads++;
      return Uint8List(5);
    }
    await cache.load('a', fetch);
    await cache.load('b', fetch);
    old.complete(Uint8List(20));
    await loading;
    await cache.load('a', fetch);
    await cache.load('c', fetch);
    await cache.load('a', fetch);
    expect(downloads, 3);
    await cache.load('b', fetch);
    expect(downloads, 4);
  });

  testWidgets('a small link preview decodes only enough pixels to cover its box', (tester) async {
    addTearDown(LinkCards.instance.forgetPictures);
    await tester.pumpWidget(Center(child: SizedBox.square(
      dimension: 76,
      child: LinkPicture(api: _PreviewApi(), path: '/test'),
    )));
    await tester.pump();
    final image = find.byType(Image);
    final provider = tester.widget<Image>(image).image as ResizeImage;
    final ratio = MediaQuery.devicePixelRatioOf(tester.element(image));
    // The preview cache rounds larger widths up into 32-pixel buckets.
    final required = (76 * 2 * ratio).ceil();
    expect(provider.width, inInclusiveRange(required, required + 31));
    await tester.pumpWidget(const SizedBox());
  }, variant: phones);

  testWidgets('thumbnail bounds preserve the short edge of a cropped avatar', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    final pixels = (40 * MediaQuery.devicePixelRatioOf(context)).ceil();
    final bytes = img.encodeGif(img.Image(width: 300, height: 200));
    expect(smallPicture(context, bytes, 40).width, (pixels * 1.5).ceil());
    expect(smallPicture(context, bytes, 40, cover: false).width, pixels);
    final square = img.encodeGif(img.Image(width: 300, height: 300));
    expect(smallPicture(context, square, 40).width, pixels);
  }, variant: phones);

  testWidgets('a tall GIF keeps a proportional, bounded still frame', (tester) async {
    await tester.runAsync(() async {
      final bytes = img.encodeGif(img.Image(width: 256, height: 1024));
      final still = await stillOf(bytes);
      expect(pictureSizeOf(still), (128, 512));
      expect(stillReady(bytes), same(still));
    });
  }, variant: phones);

  testWidgets('animated avatars pause during scrolling and resume after settling', (tester) async {
    final bytes = img.encodeGif(img.Image(width: 32, height: 32));
    Avatars.instance.put('test', bytes);
    addTearDown(Avatars.instance.clear);
    await tester.pumpWidget(const MaterialApp(home: GifsPlay(playing: true, child: Avatar('test'))));
    await tester.pump(const Duration(milliseconds: 450));
    bool enabled() => TickerMode.valuesOf(tester.element(find.byType(Image))).enabled;
    expect(enabled(), isTrue);
    noteChatScrolled();
    await tester.pump();
    expect(enabled(), isFalse);
    await tester.pump(const Duration(milliseconds: 260));
    expect(enabled(), isTrue);
  }, variant: phones);

  testWidgets('an open chat has a shadow only while it moves, and always in glass, where it shows through', (tester) async {
    final look = Appearance.instance;
    final original = look.frosted;
    addTearDown(() => look.frosted = original);
    bool shadow() => tester
        .widgetList<DecoratedBox>(find.ancestor(of: find.text('chat'), matching: find.byType(DecoratedBox)))
        .any((box) => (box.decoration as BoxDecoration).boxShadow?.isNotEmpty ?? false);
    for (final glass in [false, true]) {
      look.frosted = glass;
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), navigatorKey: nav, home: const SizedBox()));
      nav.currentState!.push(SwipeBackRoute<void>(
        builder: (_) => Scaffold(body: StatefulBuilder(builder: (_, _) => const Text('chat'))),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(shadow(), isTrue);
      await tester.pumpAndSettle();
      expect(shadow(), glass);
      final page = tester.state(find.byType(StatefulBuilder));
      final finger = await tester.startGesture(const Offset(40, 200));
      await finger.moveBy(const Offset(40, 0));
      await finger.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(shadow(), isTrue);
      await finger.up();
      await tester.pumpAndSettle();
      expect(shadow(), glass);
      expect(tester.state(find.byType(StatefulBuilder)), same(page));
      nav.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(shadow(), isTrue);
      await tester.pumpAndSettle();
    }
  }, variant: phones);

  test('a page of the solid look is never see-through, whatever the seasonal theme', () {
    // What an open chat covers isn't drawn (its own shadow, see SwipeBackRoute).
    final look = Appearance.instance;
    addTearDown(look.reset);
    for (final season in [null, ...seasonalThemes.map((theme) => theme.id)]) {
      look.setSeason(season);
      expect(buildTheme().scaffoldBackgroundColor.a, 1, reason: '$season');
    }
  });

  testWidgets('glass covers the page before with its own background, and blurs it only under a finger', (tester) async {
    final look = Appearance.instance;
    final original = look.frosted;
    addTearDown(() => look.frosted = original);
    look.frosted = true;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: const SizedBox()));
    double cover() => tester.widget<Opacity>(find.ancestor(of: find.byType(AppBackground), matching: find.byType(Opacity))).opacity;
    nav.currentState!.push(SwipeBackRoute<void>(builder: (_) => const Text('chat')));
    await tester.pump();
    // Opened with a tap: no blur in any frame, and all of the page before covered in the same time as ever.
    var before = 0.0;
    for (var ms = 16; ms <= 208; ms += 16) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byType(BackdropFilter), findsNothing, reason: 'at $ms ms');
      expect(cover(), ms < 160 ? greaterThan(before) : 1, reason: 'at $ms ms'); // the route's own: this app has none
      before = cover();
    }
    await tester.pumpAndSettle();
    // Fully in: the app's own background is right behind, a second one on top of it would be drawn for nothing.
    expect(find.byType(AppBackground), findsNothing);
    final finger = await tester.startGesture(const Offset(40, 200));
    await finger.moveBy(const Offset(40, 0));
    await finger.moveBy(const Offset(60, 0));
    await tester.pump();
    expect(find.byType(AppBackground), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing, reason: 'all of it still covered');
    await finger.moveBy(const Offset(500, 0));
    await tester.pump();
    expect(find.byType(BackdropFilter), findsOneWidget, reason: 'under the finger');
    await finger.moveBy(const Offset(-700, 0)); // all the way back in, the finger still down
    await tester.pump();
    expect(find.byType(AppBackground), findsNothing);
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.byType(AppBackground), findsNothing);
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byType(AppBackground), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsNothing);
  }, variant: phones);

  testWidgets('idle DMs ignore keyboard ticks and an incoming call shows its controls', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'))..user = User('me', 'me#0001');
    final keyboard = ValueNotifier<double>(0);
    final friend = User('friend', 'friend#0001');
    final people = <User>[];
    state.dms = [DmChat(id: 'dm', channelId: 'test', isGroup: false, title: 'DM', name: null,
        ownerId: 'me', isOwner: true, unread: 0, members: [friend], inCall: people)];
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(),
        home: Scaffold(body: DmCallPanel(state, 'test', keyboard: keyboard)))));
    final panel = find.descendant(of: find.byType(DmCallPanel), matching: find.byType(AnimatedSize));
    final idle = tester.widget(panel);
    keyboard.value = 250;
    await tester.pump();
    expect(tester.widget(panel), same(idle));
    people.add(friend);
    state.setDmCallHeight(240);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Join call'), findsOneWidget);
    state.voice
      ..dmCall = true
      ..roomId = 'dm'
      ..connecting = true;
    keyboard.value = 0;
    state.setDmCallHeight(240);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final connecting = find.text('Connecting…');
    final controls = tester.widget(connecting);
    keyboard.value = 140;
    await tester.pump();
    expect(tester.widget(connecting), same(controls));
    await tester.pumpWidget(const SizedBox());
    keyboard.dispose();
    await tester.pump(const Duration(seconds: 1));
  }, variant: phones);
}
