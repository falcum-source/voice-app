import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Offline extends Api {
  _Offline() : super('https://test.invalid');
  int requests = 0;
  final posted = Completer<ChatMessage>();
  @override
  Future<ChatMessage> sendMessage(
    String channelId,
    String text, {
    String? sendTag,
    String? replyTo,
    String? pictureId,
    List<String> morePictureIds = const [],
    bool forwarded = false,
    bool replyPing = true,
    String? storyId,
    String? fallback,
  }) {
    requests++;
    return posted.future;
  }
}

class _Watch extends LiveWatch {
  _Watch(super.api);
  int subscriptions = 0;
  @override
  void follow(String key, Future<String?> Function() refresh) {
    subscriptions++;
  }
}

void main() {
  test('warm startup and repeated channel switches render from bounded cache before network', () async {
    final raw = jsonEncode({
      'channel': {'name': 'chat', 'kind': 'server'},
      'messages': [
        for (var i = 1; i <= 40; i++)
          {
            'id': 'm$i',
            'seq': i,
            'username': 'other',
            'userId': 'u',
            'text': 'hello',
            'at': i,
          },
      ],
    });
    SharedPreferences.setMockInitialValues({
      for (var i = 0; i < 20; i++) 'chatCache.c$i': raw,
    });
    ChatCache.prefs = await SharedPreferences.getInstance();
    addTearDown(() {
      ChatCache.clear();
      ChatCache.prefs = null;
    });
    final api = _Offline();
    final live = _Watch(api);
    ChannelChat open(int i) => ChannelChat(
      api,
      'c$i',
      channelName: 'test',
      myId: 'me',
      myName: 'me',
      live: live,
    );
    final elapsed = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      final chat = open(i % 20);
      expect(chat.loaded, isTrue);
      expect(chat.messages.length, 40);
      chat.dispose();
    }
    elapsed.stop();
    expect(live.subscriptions, 100);
    // Generous guard against accidental blocking I/O or unbounded work.
    expect(elapsed.elapsedMilliseconds, lessThan(5000));
    final chat = open(0);
    addTearDown(chat.dispose);
    final send = chat.send('offline');
    expect(api.requests, 1);
    expect(chat.messages.last.pending, isTrue);
    expect(chat.messages.last.text, 'offline');
    api.posted.completeError(ApiException(0, 'offline'));
    await send;
    expect(chat.messages.last.failed, isTrue);
    expect(chat.messages.length, 41);
  });
}
