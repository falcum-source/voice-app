// The people in a voice room or call: an event about one of them builds only their part again, and whatever changes
// about someone shows at once.
import 'dart:math';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/camera.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/voice_view.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:livekit_client/livekit_client.dart' show VideoTrack, VideoTrackRenderer;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_call.dart';

class _Person {
  _Person(this.id);
  final String id;
  bool speaking = false, muted = false, deafened = false, sharing = false, mirror = false;
  VideoTrack? camera;
}

class _Voice extends VoiceController {
  var people = [for (final id in ['me', 'ann', 'bob', 'cas', 'dee']) _Person(id)];
  _Person operator [](String id) => people.firstWhere((p) => p.id == id);

  bool there = true;
  final screen = fakeCamera('screen');
  bool sharingMine = false;

  void changed() => notifyListeners();
  void speak(String id, bool yes) {
    this[id].speaking = yes;
    speakers.ping();
  }

  @override
  bool get connected => there;
  @override
  bool speakingNow(String id) => !reconnecting && people.any((p) => p.id == id && p.speaking);
  @override
  List<VoiceMember> get members => [
    for (final p in people)
      VoiceMember(id: p.id, name: '${p.id}#0001', speaking: speakingNow(p.id), muted: p.muted, isYou: p.id == 'me',
          deafened: p.deafened, sharing: p.sharing, camera: p.camera, mirrorCamera: p.mirror),
  ];
  // Your own, not opened: only a note, with everyone in a row underneath.
  @override
  List<SharedScreen> get screens =>
      [if (sharingMine) SharedScreen(id: 'me', name: 'me', track: screen, isYou: true)];
}

class _State extends AppState {
  _State(super.prefs, super.api);
  final _voice = _Voice();
  @override
  _Voice get voice => _voice;
  void changed() => notifyListeners();
}

Group _server({String nickname = '', int colour = 0xff112233, bool icon = false, bool unread = false}) {
  final group = Group.fromJson({
    'id': 'g', 'name': 'G', 'inviteCode': '',
    'rooms': [
      {'id': 'r', 'name': 'Room', 'inVoice': [if (unread) {'id': 'ann', 'username': 'ann#0001'}]},
    ],
    'channels': [{'id': 'c', 'name': 'c', 'unread': unread ? 3 : 0}],
    'roles': [{'id': 'role', 'name': 'Role', 'color': colour, 'icon': icon ? '🔥' : null}],
    'members': [
      for (final id in ['me', 'ann', 'bob', 'cas', 'dee'])
        {
          'id': id, 'username': '$id#0001', 'status': unread ? 'idle' : 'online',
          if (id == 'ann') 'roleIds': ['role'],
          if (id == 'ann' && nickname.isNotEmpty) 'nickname': nickname,
        },
    ],
  });
  // (with what the server said besides, as an answer has it)
  return Group(id: group.id, name: group.name, isOwner: false, inviteCode: '', rooms: group.rooms, members: group.members,
      channels: group.channels, roles: group.roles, rest: '$colour $icon');
}

/// How many of the people's parts were built since it was last asked, by whose.
class _Built {
  final _of = <String>[];
  _Built() {
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget as dynamic;
      final id = switch ('${element.widget.runtimeType}') {
        '_MemberTile' => widget.id,
        '_RowPerson' => widget.member.id,
        '_CallPersonPart' => widget.p.id,
        _ => null,
      };
      if (id != null) _of.add(id as String);
    };
  }
  List<String> take() {
    final all = [..._of];
    _of.clear();
    return all;
  }
}

/// What someone sees of the call: each text, icon, picture and colour, and where.
List<String> _seen(WidgetTester tester, Finder within) {
  final all = <String>[];
  void visit(Element element) {
    final widget = element.widget;
    final what = switch (widget) {
      Text() => 'text ${widget.data} ${widget.style}',
      Icon() => 'icon ${widget.icon} ${widget.color}',
      Avatar() => 'picture ${widget.name} ${widget.speaking}',
      CameraPicture() => 'camera ${widget.track.mediaStreamTrack.id} ${widget.mirror} ${widget.onSwitch != null}',
      Opacity() => 'opacity ${widget.opacity}',
      Material() => 'material ${widget.color} ${widget.shape}',
      CircleAvatar() => 'round ${widget.backgroundColor}',
      Container(:final decoration?) => 'box $decoration',
      InkWell() => 'press ${widget.onTap != null} ${widget.onSecondaryTapDown != null}',
      GestureDetector() => 'touch ${widget.onTap != null} ${widget.onSecondaryTapDown != null}',
      _ => null,
    };
    if (what != null) {
      final box = element.findRenderObject();
      all.add('$what ${box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null}');
    }
    element.visitChildren(visit);
  }

  visit(within.evaluate().single);
  return all;
}

void main() {
  const both = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android});
  late _State state;
  late _Built built;

  Future<void> open(WidgetTester tester, {bool dm = false}) async {
    tester.view
      ..physicalSize = const Size(1280, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var textures = 0;
    Map<String, Object> texture() {
      final events = MethodChannel('FlutterWebRTC/Texture${++textures}');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(events, (_) async => null);
      return {'textureId': textures};
    }
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/desktop', 'destinova/audioRoutes']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => switch (call.method) {
          'getSources' => <String, Object>{'sources': <Object>[]},
          'createVideoRenderer' => texture(),
          _ => null,
        },
      );
      tester.binding.defaultBinaryMessenger.allMessagesHandler =
          (channel, handler, message) => handler?.call(message) ?? Future.value();
      addTearDown(() => tester.binding.defaultBinaryMessenger.allMessagesHandler = null);
    }
    SharedPreferences.setMockInitialValues({});
    state = _State(await SharedPreferences.getInstance(), Api('https://test.invalid', token: 'test'))
      ..user = User('me', 'me#0001')
      ..group = dm ? null : _server()
      ..dms = [
        DmChat(id: 'dm', channelId: 'dmc', isGroup: true, title: 'DM', name: null, ownerId: 'me', isOwner: true, unread: 0,
            members: [], inCall: [User('ann', 'ann#0001'), User('bob', 'bob#0001')]),
      ];
    addTearDown(state.dispose);
    state.voice
      ..dmCall = dm
      ..groupId = dm ? 'dm' : 'g'
      ..roomId = dm ? 'dm' : 'r';
    built = _Built();
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await http.runWithClient(() async {
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            // As the home screen has them: built again for everything the app and the call say.
            body: ListenableBuilder(
              listenable: Listenable.merge([state, state.voice]),
              builder: (_, _) => dm ? DmCallPanel(state, 'dmc') : VoiceView(state, showHeader: false),
            ),
          ),
        ),
      ));
    }, () => MockClient((_) async => http.Response('{}', 404)));
    await tester.pump(const Duration(seconds: 1));
    built.take();
  }

  Future<List<String>> after(WidgetTester tester, void Function() change) async {
    built.take();
    change();
    await tester.pump();
    final parts = built.take();
    await tester.pump(const Duration(seconds: 1));
    debugOnRebuildDirtyWidget = null; // (a test must leave it as it was)
    built = _Built();
    return parts;
  }

  Future<void> done(WidgetTester tester) async {
    debugOnRebuildDirtyWidget = null;
    (state.voice..there = false).changed(); // hung up
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  for (final (where, row, dm) in [('a room', false, false), ('the row under a stream', true, false), ("a DM's call", false, true)]) {
    testWidgets('$where: only who something changed for is built again', (tester) async {
      await open(tester, dm: dm);
      final voice = state.voice;
      voice.sharingMine = row;
      voice.changed();
      await tester.pump(const Duration(seconds: 1));
      expect(await after(tester, voice.changed), isEmpty);
      expect(await after(tester, state.changed), isEmpty);
      expect(await after(tester, () => (voice..['ann'].muted = true).changed()), ['ann']);
      expect(await after(tester, () => voice.speak('bob', true)), ['bob']);
      expect(await after(tester, () => voice.speak('bob', false)), ['bob']);
      expect(await after(tester, () => (voice..['bob'].camera = fakeCamera('b')).changed()), ['bob']);
      expect(await after(tester, () => (voice..people.add(_Person('eve'))).changed()), ['eve']);
      // Someone leaves: the others keep their part, and whoever has a camera its picture.
      final camera = tester.state(find.byType(VideoTrackRenderer));
      expect(await after(tester, () => (voice..people.removeWhere((p) => p.id == 'ann')).changed()), isEmpty);
      expect(tester.state(find.byType(VideoTrackRenderer)), same(camera));
      if (!dm) {
        // Something else in the server changed: who's online and in which room, what's unread.
        expect(await after(tester, () => (state..group = _server(unread: true)).changed()), isEmpty);
        // Whoever is made again then shows the same server as the others: each its own would keep them all in memory.
        expect(await after(tester, () => (voice..['cas'].muted = true).changed()), ['cas']);
        expect({
          for (final e in find.byWidgetPredicate((w) => '${w.runtimeType}' == (row ? '_RowPerson' : '_MemberTile')).evaluate())
            identityHashCode((e.widget as dynamic).group),
        }, hasLength(1));
      }
      await done(tester);
    }, variant: both);

    testWidgets('$where: whatever happens, it shows what a new one would', (tester) async {
      final accent = cardColor, rail = railColor;
      addTearDown(() {
        cardColor = accent;
        railColor = rail;
      });
      await open(tester, dm: dm);
      final voice = state.voice;
      final view = find.byType(dm ? DmCallPanel : VoiceView);
      final random = Random(dm ? 1 : row ? 2 : 3);
      final log = <String>[];
      for (var i = 0; i < 200; i++) {
        final person = voice.people[random.nextInt(voice.people.length)];
        final what = random.nextInt(17);
        log.add('$what ${person.id}');
        switch (what) {
          case 0:
            person.muted = !person.muted;
          case 1:
            person.deafened = !person.deafened;
          case 2:
            person.sharing = !person.sharing;
          case 3:
            person.camera = person.camera == null ? fakeCamera('c$i') : null;
          case 4:
            person.mirror = !person.mirror;
          case 5:
            state.blocked = [if (random.nextBool()) User(person.id, person.id)];
          case 6:
            voice.setMutedForMe(person.id, !voice.isMutedForMe(person.id));
          case 7:
            learnNames({'id': person.id, 'username': '${person.id}#0001', 'displayName': 'Shown $i'});
          case 8:
            learnNames({'id': person.id, 'username': '${person.id}#0001', 'nameFont': random.nextBool() ? 'mono' : 'serif'});
          case 9:
            if (!dm) state.group = _server(nickname: random.nextBool() ? 'Nick $i' : '');
          case 10:
            if (!dm) state.group = _server(colour: 0xff000000 + random.nextInt(0xffffff), icon: random.nextBool());
          case 11:
            voice.speak(person.id, !person.speaking);
          case 12:
            if (voice.people.length > 2 && person.id != 'me') voice.people.remove(person);
          case 13:
            voice.people.add(_Person('new$i'));
          case 14:
            // A new look, as the app applies it: everything on screen is built again.
            cardColor = Color(0xff000000 + random.nextInt(0xffffff));
            railColor = Color(0xff000000 + random.nextInt(0xffffff));
            void restyle(Element element) {
              element.markNeedsBuild();
              element.visitChildren(restyle);
            }
            tester.element(find.byType(Scaffold)).visitChildren(restyle);
          case 15:
            voice.reconnecting = !voice.reconnecting;
          case 16:
            if (row) voice.sharingMine = !voice.sharingMine;
            if (dm) state.dmCallHeight = 300.0 + random.nextInt(300); // the call's edge dragged
        }
        random.nextBool() ? voice.changed() : state.changed();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        if (i % 5 != 4) continue;
        final kept = _seen(tester, view);
        // The same view, made from nothing.
        await tester.pumpWidget(AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: ListenableBuilder(
                key: ValueKey(i),
                listenable: Listenable.merge([state, state.voice]),
                builder: (_, _) => dm ? DmCallPanel(state, 'dmc') : VoiceView(state, showHeader: false),
              ),
            ),
          ),
        ));
        await tester.pump(const Duration(seconds: 1));
        expect(kept, _seen(tester, view), reason: log.join(', '));
      }
      await done(tester);
    }, variant: both);
  }

  testWidgets('a ring goes out as the connection drops, and a picture is back as a camera goes off', (tester) async {
    await open(tester);
    final voice = state.voice;
    bool lit() => tester.widgetList<Avatar>(find.byType(Avatar)).any((a) => a.speaking);
    voice.speak('ann', true);
    await tester.pump();
    expect(lit(), isTrue);
    (voice..reconnecting = true).changed();
    await tester.pump();
    expect(lit(), isFalse);
    final round = find.byWidgetPredicate((w) => w is Avatar && w.name == 'bob#0001');
    (voice..['bob'].camera = fakeCamera('b')).changed();
    await tester.pump(const Duration(seconds: 1));
    final picture = tester.element(round);
    (voice..['bob'].camera = null).changed();
    await tester.pump();
    expect(find.byType(CameraPicture), findsNothing);
    expect(tester.element(round), same(picture)); // it was there all along
    await done(tester);
  });

  testWidgets('someone kept through other views of the call still opens their menu, as things are now', (tester) async {
    await open(tester);
    final voice = state.voice;
    for (final row in [false, true, false, true]) {
      (voice..sharingMine = row).changed();
      await tester.pump(const Duration(seconds: 1));
      expect(await after(tester, voice.changed), isEmpty);
      final muted = voice.isMutedForMe('ann');
      await tester.tapAt(tester.getCenter(find.text('ann')), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text(muted ? 'Unmute for me' : 'Mute for me'));
      await tester.pumpAndSettle();
      expect(voice.isMutedForMe('ann'), !muted);
    }
    await done(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
