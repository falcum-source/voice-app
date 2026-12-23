import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/chat_places.dart';
import 'package:destinova/save_soon.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // What reaches the settings file, which Windows writes whole each time.
  final saved = <String, Object?>{};
  final writes = <String>[];

  setUp(() {
    saved.clear();
    writes.clear();
    const channel = MethodChannel('plugins.flutter.io/shared_preferences');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method.startsWith('getAll')) return {...saved};
      final key = (call.arguments['key'] as String).replaceFirst('flutter.', '');
      writes.add(key);
      call.method == 'remove' ? saved.remove(key) : saved[key] = call.arguments['value'];
      return true;
    });
    SharedPreferences.resetStatic();
  });

  testWidgets('dragging a look slider saves once, where it ended', (tester) async {
    final look = Appearance.instance;
    await look.load();
    addTearDown(look.reset);
    final sliders = <String, void Function(double)>{
      'glassLevel': look.setGlassLevel,
      'glassBlur': look.setGlassBlur,
      'glassDarkness': look.setGlassDarkness,
      'snowSpeed': look.setSnowSpeed,
      'snowAmount': look.setSnowAmount,
      'snowSize': look.setSnowSize,
      'textScale': look.setTextScale,
    };
    for (final MapEntry(key: name, value: move) in sliders.entries) {
      writes.clear();
      for (var i = 1; i <= 20; i++) {
        move(.8 + i / 100);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(writes, isEmpty, reason: name);
      await tester.pump(const Duration(milliseconds: 300));
      expect(writes, ['appearance.$name']);
      expect(saved['appearance.$name'], 1);
    }
    expect(look.glassLevel, 1);
  });

  testWidgets('going back to the usual look drops a save still waiting', (tester) async {
    final look = Appearance.instance;
    await look.load();
    look.setGlassLevel(.9);
    look.setSnowSize(2);
    look.reset();
    await tester.pump(const Duration(seconds: 1));
    expect(saved.keys.where((k) => k.startsWith('appearance.')), isEmpty);
    expect(look.glassLevel, .5);
  });

  testWidgets('a volume still waiting is saved at once when the app closes', (tester) async {
    final state = AppState(await SharedPreferences.getInstance(), Api('https://example.test'));
    addTearDown(state.dispose);
    for (var i = 1; i <= 20; i++) {
      saveSoon('soundboardVolume', () => state.prefs.setDouble('soundboardVolume', i / 40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(writes, isEmpty);
    unawaited(state.prepareForExit());
    await tester.pump();
    expect(writes, ['soundboardVolume']);
    expect(saved['soundboardVolume'], .5);
    await tester.pump(const Duration(seconds: 1));
    expect(writes, hasLength(1));
  });

  testWidgets('a place in a chat still waiting is saved at once when the app closes', (tester) async {
    final state = AppState(await SharedPreferences.getInstance(), Api('https://example.test'));
    addTearDown(state.dispose);
    final places = ChatPlaces.instance;
    places.record(state.prefs, 'a', (pixels: 700, oldest: 13, anchor: null, top: 0), places.generation);
    addTearDown(() => places.clear(state.prefs));
    await tester.pump(const Duration(seconds: 1));
    expect(writes, isEmpty);
    unawaited(state.prepareForExit());
    await tester.pump();
    expect(writes, [ChatPlaces.storageKey]);
    expect(saved[ChatPlaces.storageKey], contains('700'));
    await tester.pump(const Duration(seconds: 3));
    expect(writes, hasLength(1));
  });

  testWidgets('opening what is already open, or using the same emoji again, writes nothing', (tester) async {
    final state = AppState(await SharedPreferences.getInstance(), _Api())..user = User('me', 'me#0001');
    addTearDown(state.dispose);
    final channels = [TextChannel('general', 'General'), TextChannel('memes', 'Memes')];
    state.group = Group(
      id: 'team',
      name: 'Team',
      isOwner: false,
      inviteCode: '',
      rooms: [],
      members: [],
      channels: channels,
    );
    final dm = DmChat.fromJson({
      'id': 'dm',
      'channelId': 'private',
      'title': 'Ana',
      'ownerId': 'ana',
      'members': <Object>[],
      'unread': 0,
    });
    Future<void> check(void Function() act, List<String> expected) async {
      writes.clear();
      act();
      await tester.pump();
      expect(writes, expected);
      act();
      await tester.pump();
      expect(writes, expected);
    }

    await check(() => state.openChannel(channels.last), ['lastChannel.team']);
    expect(state.lastChannelId, 'memes');
    await check(() => state.openChannel(channels.first), ['lastChannel.team']);
    expect(saved['lastChannel.team'], 'general');
    await check(() => state.openDmChat(dm), ['lastView', 'lastDm']);
    expect(saved['lastView'], 'dm:dm');
    await check(state.openFriends, ['lastView']);
    expect(saved['lastView'], 'home');
    await check(() => state.noteEmojis(['👍']), ['emojiHistory']);
    await check(() => state.noteEmojis(['🎉']), ['emojiHistory']);
    expect(state.emojiHistory, ['🎉', '👍']);
    state.closeChannel(notify: false);
    await tester.pump(const Duration(seconds: 5));
  });
}

class _Api extends Api {
  _Api() : super('https://example.test');
  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) => Completer<Map<String, String?>>().future;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) => Completer<ChannelPage>().future;
  @override
  Future<(List<DmChat>, List<DmChat>, String, List<DmChat>, List<Story>)> dms() async => throw ApiException(500, '');
  @override
  Future<(Friends, String)> friends() async => throw ApiException(500, '');
}
