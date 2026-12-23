import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChannelPage _page(List<int> seqs, {bool more = false, int read = 0}) => ChannelPage.fromJson({
  'channel': {'kind': 'server', 'name': 'general'},
  'messages': [
    for (final n in seqs)
      {'seq': n, 'id': 'm$n', 'at': n, 'text': 'message $n', 'userId': 'ana', 'username': 'ana#1234'},
  ],
  'more': more,
  'mark': seqs.join(','),
  'readSeq': read,
});

class _Api extends Api {
  _Api() : super('https://example.com');
  var latest = _page([]);
  final reads = <int>[];
  final beforeSeqs = <int>[];
  bool offline = false;
  bool loseRead = false;
  Completer<ChannelPage>? older;
  Completer<void>? deleting;

  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async {
    if (offline) throw ApiException(0, 'Connection lost');
    if (before == null) return latest;
    beforeSeqs.add(before);
    return older?.future ?? Future.value(_page([]));
  }

  @override
  Future<void> markRead(String channelId, int seq) async {
    reads.add(seq);
    if (loseRead) throw ApiException(0, 'Connection lost');
  }

  @override
  Future<void> deleteMessage(String id, {bool forEveryone = true}) async => deleting?.future;
  @override
  Future<void> react(String messageId, String emoji) async {}
  @override
  Future<void> pin(String messageId, bool pinned) async {}
  @override
  Future<void> editMessage(String messageId, String text, {required String channelId}) async {}
  @override
  Future<Poll?> endPoll(String messageId) async => Poll(question: 'Which map?', options: [], ended: true);
}

class _Watch extends Fake implements LiveWatch {
  late Future<String?> Function() refresh;
  @override
  void follow(String key, Future<String?> Function() refresh, {String? initialMark}) => this.refresh = refresh;
  @override
  void unfollow(String key) {}
}

void main() {
  late _Api api;
  late _Watch live;
  late ChannelChat chat;
  void open() {
    chat = ChannelChat(api, 'general', channelName: 'general', myId: 'me', myName: 'Me', live: live);
    addTearDown(chat.dispose);
  }

  List<int> shown() => chat.messages.map((m) => m.seq).toList();

  setUp(() {
    api = _Api();
    live = _Watch();
  });
  tearDown(() {
    ChatCache.clear();
    ChatCache.prefs = null;
  });

  test('a fresh page beyond the cache leaves no gap when loading history', () async {
    SharedPreferences.setMockInitialValues({
      'flutter.chatCache.general': jsonEncode(_page([1, 2]).raw),
    });
    ChatCache.prefs = await SharedPreferences.getInstance();
    open();
    expect(shown(), [1, 2]);
    api.latest = _page([8, 9], more: true, read: 2);
    await live.refresh();
    expect(shown(), [8, 9]);
    expect(chat.more, isTrue);
    api.older = Completer()..complete(_page([1, 2, 4, 6, 7]));
    await chat.loadOlder();
    expect(api.beforeSeqs, [8]);
    expect(shown(), [1, 2, 4, 6, 7, 8, 9]);
    expect(chat.firstUnread?.seq, 4);
    expect(chat.more, isFalse);
  });

  test('overlapping pages preserve older history and a complete page removes deleted rows', () async {
    open();
    api.latest = _page([1, 3, 5]);
    await live.refresh();
    api.latest = _page([3, 5, 6], more: true);
    await live.refresh();
    expect(shown(), [1, 3, 5, 6]);
    expect(chat.more, isFalse);
    api.latest = _page([5, 6]);
    await live.refresh();
    expect(shown(), [5, 6]);
  });

  test('an old pagination response cannot splice a previous history into a new one', () async {
    open();
    api.latest = _page([3, 4], more: true);
    await live.refresh();
    api.older = Completer();
    final pending = chat.loadOlder();
    api.latest = _page([9, 10], more: true);
    await live.refresh();
    api.older!.complete(_page([1, 2]));
    await pending;
    expect(shown(), [9, 10]);
    expect(chat.more, isTrue);
  });

  test('a dropped read receipt retries on an identical page without marking a background chat', () async {
    open();
    windowActive.value = false;
    addTearDown(() => windowActive.value = true);
    api.latest = _page([1, 3]);
    await live.refresh();
    expect(api.reads, isEmpty);
    windowActive.value = true;
    api.loseRead = true;
    chat.markRead();
    await Future<void>.delayed(Duration.zero);
    api.loseRead = false;
    await live.refresh();
    await live.refresh();
    expect(api.reads, [3, 3]);
  });

  test('failed first load shows an error and successful reconnection clears it', () async {
    open();
    api.offline = true;
    await live.refresh();
    expect(chat.error, isNotNull);
    api.offline = false;
    await live.refresh();
    expect(chat.loaded, isTrue);
    expect(chat.error, isNull);
  });

  test('deleting a message still removes it when a refresh replaced the displayed object', () async {
    open();
    api.latest = _page([1, 2]);
    await live.refresh();
    api.deleting = Completer();
    final deletion = chat.delete(chat.messages.first, forEveryone: true);
    api.latest = _page([1, 2, 3]);
    await live.refresh();
    api.deleting!.complete();
    await deletion;
    expect(shown(), [2, 3]);
  });

  test('a reaction, pin, edit or ended poll shows at once when a refresh replaced the displayed object', () async {
    open();
    api.latest = _page([1, 2]);
    await live.refresh();
    final held = chat.messages.first; // its menu is open
    api.latest = _page([1, 2, 3]);
    (api.latest.raw!['messages'] as List).first['level'] = 1; // a message that stays the same keeps its object
    await live.refresh();
    expect(chat.messages.first, isNot(same(held)));
    unawaited(chat.react(held, '👍'));
    unawaited(chat.setPinned(held, true));
    unawaited(chat.edit(held, 'changed'));
    await chat.endPoll(held);
    final now = chat.messages.first;
    expect([now.myReactions.single, now.pinned, now.text, now.poll?.isOver], ['👍', true, 'changed', true]);
  });

  test('only a message still waited for counts as not reached', () async {
    open();
    api.latest = _page([50, 51], more: true);
    await live.refresh();
    api.older = Completer();
    final first = chat.focusOn('m1', 1), second = chat.focusOn('m2', 2);
    api.older!.complete(_page([2, 3], more: true));
    expect(await first, isTrue); // another was picked: no "too far back" for this one
    expect(await second, isTrue);
    expect(chat.focusId, 'm2');
    // Offline, it says so.
    api.offline = true;
    expect(await chat.focusOn('m1', 1), isFalse);
    expect(chat.olderFailed, isTrue);
    // The channel left meanwhile.
    api
      ..offline = false
      ..older = Completer();
    final left = ChannelChat(api, 'other', channelName: 'other', myId: 'me', myName: 'Me', live: live);
    await live.refresh();
    final gone = left.focusOn('m1', 1);
    left.dispose();
    api.older!.complete(_page([2, 3], more: true));
    expect(await gone, isTrue);
  });

  // Only different where the clocks change: run with TZ=Europe/Brussels to check that.
  test('yesterday is the day before on the calendar, also when the clocks change', () {
    for (var day = DateTime(2026); day.year == 2026; day = DateTime(day.year, day.month, day.day + 1)) {
      final before = DateTime(day.year, day.month, day.day - 1);
      for (final (hour, minute) in [(0, 30), (12, 0), (23, 30)]) {
        final now = DateTime(day.year, day.month, day.day, hour, minute);
        expect(ChannelChat.wasYesterday(DateTime(before.year, before.month, before.day, 13), now), isTrue, reason: '$now');
        expect(ChannelChat.wasYesterday(DateTime(now.year, now.month, now.day, 0, 10), now), isFalse, reason: '$now');
        expect(ChannelChat.wasYesterday(DateTime(now.year, now.month, now.day - 2, 13), now), isFalse, reason: '$now');
      }
    }
  });
}
