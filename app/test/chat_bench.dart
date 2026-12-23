// Run explicitly with flutter test --no-pub test/chat_bench.dart.
// Time a decoded live page through one frame of a mounted chat, excluding network and GPU.
import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Live extends LiveWatch {
  _Live(super.api);
  late Future<String?> Function() refresh;
  @override
  void follow(String key, Future<String?> Function() refresh) => this.refresh = refresh;
}

class _Api extends Api {
  _Api() : super('https://bench.invalid');
  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async => (null, null, false);

  late ChannelPage nextPage;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async => nextPage;
  @override
  Future<void> markRead(String channelId, int seq) async {}
  @override
  Future<void> setTyping(String channelId, bool typing) async {}
}

ChannelPage _page(int first, int last, int tick) => ChannelPage.fromJson({
  'channel': {'kind': 'server', 'name': 'Room'},
  'messages': [
    for (var i = first; i <= last; i++)
      {
        'id': 'm$i',
        'seq': i,
        'userId': i.isEven ? 'me' : 'friend',
        'username': i.isEven ? 'me#0001' : 'friend#0002',
        'mine': i.isEven,
        'text': 'message $i',
        'at': 1767225600000 + 30000 * i,
      },
  ],
  'more': first > 1,
  'mark': '$tick',
  'readSeq': last,
  'reads': [
    {'userId': 'friend', 'username': 'friend#0002', 'seq': last - tick % 2},
  ],
  'members': 2,
});

void main() {
  for (final size in [50, 20000]) {
    testWidgets('$size messages', (tester) async {
      for (final name in [
        'FlutterWebRTC.Method',
        'FlutterWebRTC.Event',
        'destinova/audioRoutes',
        'destinova/desktop',
      ]) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(name),
          (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
        );
      }
      SharedPreferences.setMockInitialValues({});
      final api = _Api();
      final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
      final members = size == 50 ? 50 : 3000;
      state.group = Group(
        id: 'group',
        name: 'Group',
        isOwner: false,
        inviteCode: '',
        rooms: [],
        roles: [
          for (final platform in ['web', 'windows', 'ios', 'android']) Role(platform, platform, 0, platform: platform),
        ],
        members: [
          for (var i = 1; i < members - 1; i++)
            User('u$i', '${i % 5 == 0 ? 'player' : 'user'}$i#1234', nickname: i % 7 == 0 ? 'Nick$i' : null),
          User('friend', 'friend#0002'),
          state.user!,
        ],
      );
      final live = _Live(api);
      final chat = ChannelChat(api, 'room', channelName: 'Room', myId: 'me', myName: 'me#0001', live: live);
      addTearDown(chat.dispose);
      api.nextPage = _page(1, size, 0);
      await live.refresh();
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            home: Scaffold(body: ChatView(state, chat, showHeader: false, showCall: false)),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      var newest = size;
      // Measure arrivals before receipts so implementations which rebuild
      // history on every receipt get the same arrival warmup as those which don't.
      // End on a message of ours so every receipt toggles its delivery label.
      for (final event in ['arrival', 'receipt']) {
        final times = <int>[];
        for (var tick = 1; tick <= 52; tick++) {
          if (event == 'arrival') newest++;
          api.nextPage = _page(newest - 49, newest, tick);
          final watch = Stopwatch()..start();
          await live.refresh();
          await tester.pump(const Duration(milliseconds: 100));
          if (tick > 21) times.add(watch.elapsedMicroseconds);
          expect(chat.messages.length, newest);
          expect(chat.messages.last.seq, newest);
          expect(chat.reads.single.seq, newest - tick % 2);
          await tester.pump(const Duration(seconds: 1));
        }
        times.sort();
        debugPrint('$size messages, $event — median ${times[15]} µs, p90 ${times[27]} µs');
      }
      // Measure just the synchronous text input listener, excluding layout.
      final input = tester.widget<TextField>(find.byType(TextField)).controller!;
      final samples = <int>[];
      const handle = '@player20';
      for (var i = 0; i < 28; i++) {
        final watch = Stopwatch()..start();
        for (var n = 1; n <= handle.length; n++) {
          input.value = TextEditingValue(
            text: handle.substring(0, n),
            selection: TextSelection.collapsed(offset: n),
          );
        }
        if (i >= 7) samples.add(watch.elapsedMicroseconds);
        await tester.pump();
      }
      samples.sort();
      debugPrint(
        '$size messages, $members members, mention input — '
        'median ${samples[10] / handle.length} µs/key, p90 ${samples[18] / handle.length} µs/key',
      );
      input.clear();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
