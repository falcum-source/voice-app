import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/e2ee.dart' show unreadableText;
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
  Completer<ChannelPage>? older, newest;
  Completer<void>? deleting;

  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async {
    if (offline) throw ApiException(0, 'Connection lost');
    if (before == null) return newest?.future ?? latest;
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

  test('what this device kept of a chat stays as it is where the server says the same', () async {
    Map<String, dynamic> page(Map<int, Map<String, dynamic>> changed, {String kind = 'server'}) => {
      ..._page([1, 2, 3, 4, 5], read: 3).raw!,
      'channel': {'kind': kind, 'name': 'general', 'slowMode': 10},
      'messages': [
        for (final m in _page([1, 2, 3, 4, 5]).raw!['messages'] as List)
          <String, dynamic>{...m as Map, ...?changed[m['seq']]},
      ],
    };
    Future<List<ChatMessage>> openKept(Map<String, dynamic> kept) async {
      ChatCache.clear();
      SharedPreferences.setMockInitialValues({'flutter.chatCache.general': jsonEncode(kept)});
      ChatCache.prefs = await SharedPreferences.getInstance();
      open();
      expect(shown(), [1, 2, 3, 4, 5]);
      return chat.messages;
    }

    List<int> same(List<ChatMessage> before) => [
      for (final (i, m) in chat.messages.indexed) if (identical(m, before[i])) m.seq,
    ];

    // One was edited since: only that one is another. All around them is what the server says now.
    var kept = await openKept(page({}));
    api.latest = ChannelPage.fromJson(page({2: {'text': 'edited'}}));
    await live.refresh();
    expect(same(kept), [1, 3, 4, 5]);
    expect(chat.messages[1].text, 'edited');
    expect(chat.firstUnread?.seq, 4);
    expect(chat.slowMode, 10);
    expect(api.reads, [5]);

    // Reacted to at once, and the server has nothing of it: as the server says.
    kept = await openKept(page({}));
    await chat.react(kept[2], '👍');
    expect(chat.messages[2].reactions, hasLength(1));
    await live.refresh();
    expect(chat.messages[2].reactions, isEmpty);

    // Words that couldn't be opened here, until the key came.
    kept = await openKept(page({4: {'text': unreadableText}}, kind: 'dm'));
    api.latest = ChannelPage.fromJson(page({4: {'text': unreadableText}}, kind: 'dm'));
    await live.refresh();
    expect(same(kept), [1, 2, 3, 4, 5]);
    api.latest = ChannelPage.fromJson(page({4: {'text': 'opened'}}, kind: 'dm'));
    await live.refresh();
    expect(chat.messages[3].text, 'opened');
    kept = await openKept(page({4: {'text': unreadableText}}, kind: 'dm'));
    await live.refresh();
    expect(same(kept), [1, 2, 3, 5]);
    expect(chat.messages[3].text, 'opened');
  });

  test('a chat kept on this device shows the names it was kept with, until the server says something newer', () async {
    Map<String, dynamic> page(String? name) => {
      ..._page([1, 2]).raw!,
      'messages': [
        for (final m in _page([1, 2]).raw!['messages'] as List)
          {...m as Map, 'username': 'left#0001', 'displayName': ?name},
      ],
    };
    SharedPreferences.setMockInitialValues({
      'flutter.chatCache.general': jsonEncode(page('Someone who left')),
    });
    ChatCache.prefs = await SharedPreferences.getInstance();
    expect(shownName('left#0001'), 'left', reason: 'in none of the lists the app has');
    open();
    expect(shownName('left#0001'), 'Someone who left');

    // The answer says the same: no name on screen changes.
    final turn = namesTurn;
    learnNames(page('Someone who left'));
    expect(namesTurn, turn);
    learnNames(page('Someone else now'));
    expect(namesTurn, turn + 1);
    chat = ChannelChat(api, 'general', channelName: 'general', myId: 'me', myName: 'Me', live: live);
    addTearDown(chat.dispose);
    expect(shownName('left#0001'), 'Someone else now');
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

  group('a tapped message newer than the ones here', () {
    Future<void> keep(List<int> seqs) async {
      SharedPreferences.setMockInitialValues({
        'flutter.chatCache.general': jsonEncode(_page(seqs, more: true).raw),
      });
      ChatCache.prefs = await SharedPreferences.getInstance();
    }

    /// Whether [focus] is still waiting once everything else had its turn.
    Future<bool> waits(Future<bool> focus) async {
      var done = false;
      unawaited(focus.whenComplete(() => done = true));
      await Future<void>.delayed(const Duration(milliseconds: 250)); // two looks of its own
      return !done;
    }

    test('waits for the first page from the server, without loading older ones', () async {
      await keep([5, 6]);
      open();
      api.newest = Completer();
      final page = live.refresh();
      final focus = chat.focusOn('m9', null);
      expect(await waits(focus), isTrue);
      api.newest!.complete(_page([8, 9], more: true, read: 6));
      await page;
      expect(await focus, isTrue);
      expect(chat.focusId, 'm9');
      expect(api.beforeSeqs, isEmpty);
    });

    test('waits for the page on its way in a chat that was already open', () async {
      open();
      api.latest = _page([5, 6], more: true);
      await live.refresh();
      api.newest = Completer();
      final page = live.refresh();
      final focus = chat.focusOn('m7', null);
      expect(await waits(focus), isTrue);
      api.newest!.complete(_page([5, 6, 7], more: true));
      await page;
      expect(await focus, isTrue);
      expect(api.beforeSeqs, isEmpty);
    });

    test('is looked for in older pages once the newest page lacks it', () async {
      open();
      api.latest = _page([5, 6], more: true);
      await live.refresh();
      expect(await chat.focusOn('m1', null), isFalse);
      expect(api.beforeSeqs, [5]);
    });

    test('ends the wait when the server can’t be reached', () async {
      await keep([5, 6]);
      open();
      api.offline = true;
      final page = live.refresh();
      final focus = chat.focusOn('m9', null);
      await page;
      expect(chat.error, isNotNull);
      expect(await focus, isFalse);
      expect(chat.olderFailed, isTrue);
    });

    test('makes way for another one asked for meanwhile, and for the chat closing', () async {
      await keep([5, 6]);
      final kept = ChannelChat(api, 'general', channelName: 'general', myId: 'me', myName: 'Me', live: live);
      final first = kept.focusOn('m9', null), second = kept.focusOn('m6', 6);
      expect(await second, isTrue);
      expect(await first, isTrue);
      expect(kept.focusId, 'm6');
      final third = kept.focusOn('m9', null);
      kept.dispose();
      expect(await third, isTrue);
      expect(api.beforeSeqs, isEmpty);
    });

    test('doesn’t hold up an older one, like a search result', () async {
      await keep([5, 6]);
      open();
      api
        ..newest = Completer()
        ..older = Completer();
      final page = live.refresh();
      final focus = chat.focusOn('m2', 2);
      expect(api.beforeSeqs, [5]); // asked for at once
      api.older!.complete(_page([2, 3], more: true));
      expect(await focus, isTrue);
      api.newest!.complete(_page([5, 6], more: true));
      await page;
    });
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
