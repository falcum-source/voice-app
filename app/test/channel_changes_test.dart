// The open chat asks only for what changed around its messages (who is typing, who has read) while they stay the same.
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/e2ee.dart' show unreadableText;
import 'package:destinova/live.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Watch extends LiveWatch {
  _Watch(super.api);
  late Future<String?> Function() refresh;
  @override
  void follow(String key, Future<String?> Function() refresh) => this.refresh = refresh;
}

Map<String, dynamic> _message(int seq, String text) =>
    {'id': 'm$seq', 'userId': 'ben', 'username': 'ben', 'mine': false, 'text': text, 'at': seq, 'seq': seq};
Map<String, dynamic> _read(String who, int seq) => {'userId': who, 'username': who, 'seq': seq, 'at': seq * 1000};

/// A server with one channel: [whole] is its page, [change] what it answers when only that is asked for.
class _Server {
  final asked = <String?>[]; // the `since` of each look at the channel
  Map<String, dynamic> whole = {
    'channel': {'id': 'c', 'kind': 'server', 'name': 'room', 'groupId': 'g'},
    'retrySafe': true, 'changes': true, 'more': false, 'typing': [], 'members': 6, 'readSeq': 2, 'mark': 'a.1',
    'messages': [_message(1, 'one'), _message(2, 'two')],
    'reads': [_read('ben', 1), _read('cy', 2)],
  };
  Map<String, dynamic>? change;
  int status = 200;

  Future<http.Response> answer(http.Request req) async {
    if (req.method == 'GET' && req.url.path.endsWith('/messages')) {
      final since = req.url.queryParameters['since'];
      asked.add(since);
      if (status != 200) return http.Response('{"error":"No"}', status);
      return http.Response.bytes(utf8.encode(jsonEncode(since != null && change != null ? change : whole)), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }
    return http.Response('{}', 200);
  }

  Map<String, dynamic> changed(String mark, {List<String> typing = const [], List<Object> reads = const [], int members = 6}) => {
    'same': true, 'retrySafe': true, 'mark': mark, 'typing': typing, 'reads': reads, 'members': members, 'readSeq': 2,
    if ((whole['channel'] as Map)['kind'] == 'server') 'readsSince': true,
  };
}

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = ChatCache.prefs = await SharedPreferences.getInstance();
    ChatCache.forget('c');
  });
  tearDown(() => ChannelChat.wholeEvery = const Duration(seconds: 20));

  Future<void> open(Future<void> Function(_Server server, ChannelChat chat, Future<String?> Function() look) check) async {
    final server = _Server();
    await http.runWithClient(() async {
      final watch = _Watch(Api('https://test.invalid', token: 'session', prefs: prefs));
      final chat = ChannelChat(watch.api, 'c', channelName: 'room', myId: 'me', myName: 'me', live: watch);
      expect(await watch.refresh(), 'a.1');
      await check(server, chat, () => watch.refresh());
      chat.dispose();
    }, () => MockClient(server.answer));
  }

  test('typing and reading come without the messages, and end up as in a whole page', () => open((server, chat, look) async {
    var rebuilt = 0, receipts = 0;
    chat.addListener(() => rebuilt++);
    chat.receiptChanges.addListener(() => receipts++);
    final messages = chat.messages;
    server.change = server.changed('a.2', typing: ['cy']);
    expect(await look(), 'a.2');
    expect(chat.typing, ['cy']);
    expect(receipts, 0);
    // The mark moves on with each answer; someone new, someone further, and someone who marked it unread.
    server.change = server.changed('a.3', reads: [_read('cy', 1), _read('dan', 2), _read('ana', 2)]);
    await look();
    expect(chat.typing, isEmpty);
    expect([for (final r in chat.reads) (r.userId, r.seq)], [('ana', 2), ('ben', 1), ('cy', 1), ('dan', 2)]);
    expect(chat.receiptFor(messages.last), 'Seen by ana, dan');
    expect(receipts, 1);
    server.change = server.changed('a.4', reads: [_read('ben', 2)]);
    await look();
    expect(server.asked, [null, 'a.1', 'a.2', 'a.3']);
    expect([for (final r in chat.reads) (r.userId, r.seq)], [('ana', 2), ('ben', 2), ('cy', 1), ('dan', 2)]);
    // The messages weren't touched, and the page kept on the device knows it too.
    expect(identical(chat.messages, messages), isTrue);
    expect(rebuilt, 0);
    expect([for (final r in ChatCache.read('c')!['reads'] as List) (r['userId'], r['seq'])],
        [('ana', 2), ('ben', 2), ('cy', 1), ('dan', 2)]);
    expect((ChatCache.read('c')!['messages'] as List), hasLength(2));
    // A new message: the server answers with the page, whatever was asked, but the marks still only for who read since.
    server.change = {
      ...server.whole, 'mark': 'a.5', 'messages': [_message(1, 'one'), _message(2, 'two'), _message(3, 'three')],
      'reads': [_read('ben', 3)], 'readsSince': true,
    };
    expect(await look(), 'a.5');
    expect(server.asked.last, 'a.4');
    expect(chat.messages.last.text, 'three');
    expect(chat.receiptFor(chat.messages.last), 'Seen by ben');
    expect([for (final r in chat.reads) (r.userId, r.seq)], [('ana', 2), ('ben', 3), ('cy', 1), ('dan', 2)]);
    // What's kept on the device is a page like any other.
    expect(ChatCache.read('c')!.containsKey('readsSince'), isFalse);
    expect([for (final r in ChatCache.read('c')!['reads'] as List) (r['userId'], r['seq'], r['at'])],
        [('ana', 2, 2000), ('ben', 3, 3000), ('cy', 1, 1000), ('dan', 2, 2000)]);
    // And the same page whole changes nothing.
    rebuilt = receipts = 0;
    server.change = null;
    server.whole = {
      ...server.whole, 'mark': 'a.5', 'messages': [_message(1, 'one'), _message(2, 'two'), _message(3, 'three')],
      'reads': [_read('ana', 2), _read('ben', 3), _read('cy', 1), _read('dan', 2)],
    };
    await look();
    expect((rebuilt, receipts), (0, 0));
  }));

  test('the whole page is asked for when the one here can’t be trusted', () => open((server, chat, look) async {
    Future<String?> since() async {
      await look();
      return server.asked.last;
    }

    expect(await since(), 'a.1');
    // A reaction here, that the server hasn't answered yet: its next page is the one that counts.
    final reacting = chat.react(chat.messages.last, '👍');
    expect(await since(), isNull);
    await reacting;
    await look();
    expect(await since(), 'a.1');
    // Now and then anyway, also when every answer had other messages: it counts from the last whole one.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final small = Stopwatch()..start();
    server.change = {...server.whole, 'messages': [_message(1, 'one')], 'readsSince': true};
    expect(await since(), 'a.1');
    ChannelChat.wholeEvery = small.elapsed + const Duration(milliseconds: 100);
    expect(await since(), isNull);
    server.change = null;
    ChannelChat.wholeEvery = const Duration(seconds: 20);
    // Someone joined or left: the readers here are another list.
    server.change = server.changed('a.9', members: 5);
    server.whole = {...server.whole, 'mark': 'a.9', 'members': 5, 'reads': [_read('cy', 2)]};
    server.asked.clear();
    expect(await look(), 'a.9');
    expect(server.asked, ['a.1', null]);
    expect(chat.members, 5);
    expect([for (final r in chat.reads) r.userId], ['cy']);
    server.change = null;
    // A server from before it could.
    server.whole = {...server.whole}..remove('changes');
    await look();
    expect(await since(), isNull);
    // Not allowed in anymore: nothing stays.
    server.status = 404;
    expect(await look(), isNull);
    expect(chat.messages, isEmpty);
  }));

  test('a DM gets everyone’s receipts, and its whole page while a message can’t be opened', () => open((server, chat, look) async {
    server.whole = {
      ...server.whole, 'channel': {'id': 'c', 'kind': 'dm', 'name': 'ben', 'groupId': 'g'}, 'members': 2, 'mark': 'a.2',
      'reads': [_read('ben', 1)], 'messages': [_message(1, 'one'), _message(2, unreadableText)],
    };
    await look();
    await look();
    expect(server.asked.last, isNull);
    // The same for one that's only quoted.
    server.whole = {
      ...server.whole,
      'messages': [_message(1, 'one'), {..._message(2, 'two'), 'replyTo': {'id': 'm0', 'username': 'me', 'text': unreadableText}}],
    };
    await look();
    await look();
    expect(server.asked.last, isNull);
    server.whole = {...server.whole, 'mark': 'a.3', 'messages': [_message(1, 'one'), _message(2, 'two')]};
    await look();
    server.change = server.changed('a.4', members: 2, reads: [_read('ben', 2)]);
    await look();
    expect(server.asked.last, 'a.3');
    expect(chat.reads.single.seq, 2);
    // They restricted you: "Seen" goes away.
    server.change = server.changed('a.5', members: 2);
    await look();
    expect(chat.reads, isEmpty);
    expect(ChatCache.read('c')!['reads'], isEmpty);
  }));
}
