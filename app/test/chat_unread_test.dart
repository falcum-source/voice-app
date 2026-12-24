import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/message_history.dart';
import 'package:destinova/message_matches.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/video_view.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/chat_timeline.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/role_name.dart';
import 'package:destinova/ui/row_parts.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_active.dart' show inSystemPlayer, watchWindowActive, windowActive;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('http://test');
  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async => (null, null, false);

  late ChannelPage messagePage;
  final marks = <int>[];
  final posts = <({String tag, Completer<ChatMessage> result})>[];
  final uploads = <Completer<ChatPicture>>[];
  final files = <Completer<(ChatFile?, ChatVoice?)>>[];
  final postedIds = <List<String>>[];
  var downloads = 0;

  @override
  Future<(Uint8List?, bool)> picturePreview(ChatPicture picture, int width) async => (await this.picture(picture), false);
  @override
  Future<Uint8List?> picture(ChatPicture picture) async {
    downloads++;
    return null;
  }

  @override
  Future<ChatPicture> uploadPicture(String channelId, OutgoingPicture picture) {
    final upload = Completer<ChatPicture>();
    uploads.add(upload);
    return upload.future;
  }

  @override
  Future<(ChatFile?, ChatVoice?)> uploadFile(
    String channelId,
    OutgoingFile file,
  ) {
    final upload = Completer<(ChatFile?, ChatVoice?)>();
    files.add(upload);
    return upload.future;
  }

  final typingUpdates = <bool>[];
  Completer<ChannelPage>? delayed;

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
    final result = Completer<ChatMessage>();
    postedIds.add([?pictureId, ...morePictureIds]);
    posts.add((tag: sendTag!, result: result));
    return result.future;
  }

  @override
  Future<void> setTyping(String channelId, bool typing) async =>
      typingUpdates.add(typing);

  @override
  Future<ChannelPage> messages(
    String channelId, {
    int? before,
    String? mark,
  }) async => delayed == null ? messagePage : await delayed!.future;

  Completer<void>? readBarrier;
  int? unreadFrom;

  @override
  Future<void> markRead(String channelId, int seq) async {
    marks.add(seq);
    await readBarrier?.future;
  }

  @override
  Future<int> markUnread(String channelId, int seq) async {
    unreadFrom = seq;
    return seq - 1;
  }
}

class _Watch extends LiveWatch {
  _Watch(super.api);
  late Future<String?> Function() refresh;

  @override
  void follow(String key, Future<String?> Function() refresh) =>
      this.refresh = refresh;

  int retries = 0;
  @override
  void retry(String key) => retries++;
}

ChatMessage _message(int seq, {bool mine = false, bool deleted = false}) =>
    ChatMessage(
      id: 'm$seq',
      seq: seq,
      userId: mine ? 'me' : 'friend',
      username: 'name',
      mine: mine,
      deleted: deleted,
      text: 'message',
      at: DateTime(2026),
    );

ChannelPage _page(List<ChatMessage> messages, {int? read, bool more = false}) =>
    ChannelPage(
      name: 'Chat',
      messages: messages,
      more: more,
      mark: 'mark',
      typing: [],
      reads: [],
      members: 2,
      readSeq: read,
    );

void main() {
  const layouts = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  });
  late _Api api;
  late _Watch watch;
  late ChannelChat chat;
  setUp(() {
    ChatCache.clear(); // what the last test left unsent
    api = _Api();
    watch = _Watch(api);
    chat = ChannelChat(
      api,
      'id',
      channelName: 'Chat',
      myId: 'me',
      myName: 'Me',
      live: watch,
    );
    addTearDown(chat.dispose);
  });

  group('its notification tapped with the chat still on screen', () {
    tearDown(() => windowActive.value = true);
    final before = [for (var i = 1; i < 4; i++) _message(i)];
    final after = [for (var i = 1; i < 29; i++) _message(i)];

    Future<void> away() async {
      api.messagePage = _page(before, read: 3);
      await watch.refresh();
      windowActive.value = false;
      chat.visibleChanged();
    }

    void back() {
      windowActive.value = true;
      chat.visibleChanged();
    }

    void stays() {
      expect(chat.unread.count, 25);
      expect(chat.unread.first?.seq, 4);
      expect(chat.openedReadSeq, 3);
    }

    for (final (step, name) in [
      (0, 'before the app is in front'),
      (1, 'while the newest messages are on their way'),
      (2, 'once they’re here'),
    ]) {
      test('what came while you were away is new ($name)', () async {
        await away();
        if (step == 0) chat.reopened();
        back();
        api.delayed = Completer();
        final refreshing = watch.refresh();
        if (step == 1) chat.reopened();
        // The server may have heard already that these are read.
        api.delayed!.complete(_page(after, read: 3));
        await refreshing;
        expect(api.marks, [28]);
        if (step == 2) chat.reopened();
        stays();
        expect(chat.reopenedTurn, 1);
        // Only asked for again when nothing was on its way.
        expect(watch.retries, step == 2 ? 1 : 0);
        api.delayed = null;
        api.messagePage = _page([...after, _message(29)], read: 28);
        if (step == 2) {
          api.messagePage = _page(after, read: 28);
          await watch.refresh();
          stays();
          api.messagePage = _page([...after, _message(29)], read: 28);
        }
        await watch.refresh(); // one that comes while you watch isn't
        stays();
        chat.clearUnread();
        expect(chat.unread.count, 0);
      });
    }

    test('nothing is when nothing came, nor what comes after', () async {
      await away();
      chat.reopened();
      back();
      await watch.refresh();
      expect(chat.unread.count, 0);
      api.messagePage = _page([...before, _message(4)], read: 3);
      await watch.refresh();
      expect(chat.unread.count, 0);
    });

    test('what you read on another device isn’t', () async {
      await away();
      chat.reopened();
      back();
      api.messagePage = _page(after, read: 27);
      await watch.refresh();
      expect(chat.unread, (count: 1, first: after.last));
    });

    test('the tapped message is waited for, not looked for in older pages', () async {
      api.messagePage = _page(before, read: 3, more: true);
      await watch.refresh();
      windowActive.value = false;
      chat.visibleChanged();
      chat.reopened();
      final focus = chat.focusOn('m28', null);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(chat.loadingOlder, isFalse);
      expect(chat.messages, hasLength(3));
      back();
      api.messagePage = _page(after, read: 3, more: true);
      await watch.refresh();
      expect(await focus, isTrue);
      expect(chat.focusId, 'm28');
      expect(chat.messages.first.seq, 1);
    });
  });

  test('what comes behind Android’s small video window stays unread until you’re back', () async {
    api.messagePage = _page([_message(1)], read: 1);
    await watch.refresh();
    watchWindowActive();
    addTearDown(() => inSystemPlayer.value = false);
    inSystemPlayer.value = true;
    chat.visibleChanged();
    api.messagePage = _page([_message(1), _message(2)], read: 1);
    await watch.refresh();
    expect(api.marks, isEmpty);
    expect(chat.messages.last.seq, 2);
    inSystemPlayer.value = false;
    chat.visibleChanged();
    expect(api.marks, [2]);
  });

  test('a manual unread waits for outstanding receipts and holds through refresh', () async {
    api.readBarrier = Completer<void>();
    final last = _message(3);
    api.messagePage = _page([last], read: 1);
    await watch.refresh();
    expect(api.marks, [3]);
    final operation = chat.markUnread(last);
    await Future<void>.delayed(Duration.zero);
    expect(api.unreadFrom, isNull);
    api.readBarrier!.complete();
    await operation;
    expect(api.unreadFrom, 3);
    await watch.refresh();
    expect(chat.markedUnread, isTrue);
    expect(api.marks, [3]);
    api.messagePage = _page([last, _message(4)], read: 2);
    await watch.refresh();
    expect(api.marks, [3, 4]);
  });

  test('a scroll and a search share the older page and keep one copy per row', () async {
    api.messagePage = _page([_message(7)], more: true);
    await watch.refresh();
    api.delayed = Completer<ChannelPage>();
    final loading = chat.loadOlder();
    final focus = chat.focusOn('m5', 5);
    var joined = false;
    final other = chat.loadOlder().then((_) => joined = true);
    await Future<void>.delayed(Duration.zero);
    expect(joined, isFalse);
    api.delayed!.complete(_page([_message(5), _message(5), _message(6)]));
    await loading;
    await other;
    expect(await focus, isTrue);
    expect(chat.messages.map((m) => m.seq), [5, 6, 7]);
    expect(chat.loadingOlder, isFalse);
  });

  test('local searches follow edits and use server cursors across overlapping results', () {
    final search = MessageMatches();
    final m = _message(2)..text = 'CAFÉ and 🎵';
    expect(search.matches(m, ['café', '🎵']), isTrue);
    m.text = 'NEW words';
    expect(search.matches(m, ['café']), isFalse);
    expect(search.matches(m, ['new', 'word']), isTrue);
    SearchHit hit(int n) => SearchHit(_message(n), channelId: 'id', channelName: 'chat');
    final hits = search.merge([], SearchPage([hit(9), hit(8)], more: true))..addAll([hit(6), hit(2)]);
    expect(search.beforeSeq, 8);
    final all = search.merge(hits, SearchPage([hit(7), hit(6), hit(4)]));
    expect(all.map((h) => h.message.seq), [9, 8, 7, 6, 4, 2]);
    expect(search.beforeSeq, 4);
  });

  test(
    'the opening boundary survives a live update and pending messages',
    () async {
      final first = _message(3);
      api.messagePage = _page([
        _message(1),
        _message(2, mine: true),
        first,
        _message(4),
      ], read: 1);
      await watch.refresh();
      expect(chat.unread, (count: 2, first: first));
      final pending = _message(0, mine: true);
      chat.messages.add(pending);
      api.messagePage = _page([
        _message(4, deleted: true),
        _message(5),
      ], read: 4, more: true); // The earlier messages are still on the server.
      await watch.refresh();
      expect(chat.messages.map((m) => m.seq), [1, 2, 3, 5, 0]);
      expect(chat.unread, (count: 1, first: first));
      expect(api.marks, [4, 5]);
      first.deleted = true;
      expect(chat.unreadCount, 0);
      first.deleted = false;
      expect(chat.firstUnread, same(first));
      chat.clearUnread();
      expect(chat.unreadCount, 0);
      expect(chat.firstUnread, isNull);
    },
  );

  test('refresh preserves an ordered prefix, gaps and pending sends across empty and deleted pages', () async {
    final history = [for (var i = 1; i <= 5000; i++) _message(i * 3)];
    api.messagePage = _page(history, read: 14994);
    await watch.refresh();
    final a = _message(0, mine: true), b = _message(0, mine: true);
    chat.messages.addAll([a, b]);
    final old = chat.messages;
    final replacement = _message(15000);
    api.messagePage = _page([_message(14997, deleted: true), replacement, _message(15003)], more: true);
    await watch.refresh();
    expect(chat.messages[4997], same(history[4997]));
    expect(chat.messages.skip(4998).map((m) => m.seq), [15000, 15003, 0, 0]);
    expect(chat.unread, (count: 1, first: replacement));
    expect(old[4998], same(history[4998]));
    api.messagePage = _page([]);
    await watch.refresh();
    expect(chat.messages, [a, b]);
    expect(chat.unreadCount, 0);
    api.messagePage = _page([_message(15006)]);
    await watch.refresh();
    expect(chat.messages.map((m) => m.seq), [15006, 0, 0]);
  });

  test('partial history counts loaded messages and waits for the real first unread', () async {
    final six = _message(6);
    api.messagePage = _page([six, _message(7)], read: 2, more: true);
    await watch.refresh();
    expect(chat.unreadCount, 2);
    expect(chat.unreadAllLoaded, isFalse);
    expect(chat.firstUnread, isNull);
    final four = _message(4);
    api.messagePage = _page([
      _message(3, mine: true),
      four,
      _message(5, deleted: true),
      _message(6),
    ], more: true);
    expect(await chat.loadUnread(pages: 1), isTrue);
    expect(chat.unreadCount, 3);
    expect(chat.firstUnread, same(four));
    expect(chat.messages[2], same(six));
    expect(chat.messages.map((m) => m.seq), [3, 4, 6, 7]);
    chat.clearUnread();
    expect(chat.unreadAllLoaded, isTrue);
  });

  test('unknown read position, empty history and all-read pages', () async {
    api.messagePage = _page([_message(4)], more: true);
    await watch.refresh();
    expect(chat.unreadCount, 0);
    expect(chat.unreadAllLoaded, isFalse);
    api.messagePage = _page([_message(4)], read: 4);
    await watch.refresh();
    expect(chat.firstUnread, isNull);
    api.messagePage = _page([]);
    await chat.loadOlder();
    expect(chat.unreadAllLoaded, isTrue);
    expect(chat.unreadCount, 0);
  });
  Future<void> mount(WidgetTester tester) async {
    for (final name in [
      'FlutterWebRTC.Method',
      'FlutterWebRTC.Event',
      'destinova/audioRoutes',
      'destinova/desktop',
    ]) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources'
            ? <String, Object>{'sources': <Object>[]}
            : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), api);
    state.user = User('me', 'me#0001');

    api.messagePage = _page([_message(1, mine: true)], read: 1);
    await watch.refresh();
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: ChatView(state, chat, showHeader: false, showCall: false),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.showKeyboard(find.byType(TextField));
    await tester.pump();
  }

  ChatMessage saved(int seq, String text, {String? tag}) =>
      ChatMessage.fromJson({
        'id': 'server-$seq',
        'seq': seq,
        'text': text,
        'mine': true,
        'userId': 'me',
        'username': 'me',
        'at': DateTime.now().millisecondsSinceEpoch,
        'sendTag': tag,
      });

  test('closing a long chat releases history while a send and a refresh finish', () async {
    final oldWatch = _Watch(api);
    final old = ChannelChat(api, 'old', channelName: 'Old', myId: 'me', myName: 'Me', live: oldWatch);
    api.messagePage = _page([for (var i = 1; i <= 5000; i++) _message(i)]);
    await oldWatch.refresh();
    old.reads = [ReadMark('u', 'name', 5000)];
    final send = old.send('last');
    final shown = old.messages;
    expect(shown, hasLength(5001));
    expect(shown.last.pending, isTrue);
    final response = api.delayed = Completer<ChannelPage>();
    final waiting = oldWatch.refresh();
    old.dispose();
    expect(old.messages, isEmpty);
    expect(old.reads, isEmpty);
    expect(shown, hasLength(5001));
    final savedMessage = saved(5001, 'last', tag: api.posts.single.tag);
    api.posts.single.result.complete(savedMessage);
    await send;
    response.complete(_page([savedMessage]));
    expect(await waiting, isNull);
    expect(api.posts, hasLength(1));
    expect(old.messages, isEmpty);
    expect(savedMessage.localId, isNull);
  });

  testWidgets(
    'switching loaded channels drops previous history and keeps the composer still',
    (tester) async {
      await mount(tester);
      final state = tester.widget<ChatView>(find.byType(ChatView)).state;
      final secondWatch = _Watch(api);
      final second = ChannelChat(
        api,
        'second',
        channelName: 'Second',
        myId: 'me',
        myName: 'Me',
        live: secondWatch,
      );
      addTearDown(second.dispose);
      api.messagePage = _page([saved(2, 'New channel')], read: 2);
      await secondWatch.refresh();
      Future<void> show(ChannelChat current) => tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: ChatView(
                state,
                current,
                key: ValueKey(current.channelId),
                showCall: false,
              ),
            ),
          ),
        ),
      );
      final old = find.byKey(const ValueKey('row:m1'));
      final next = find.byKey(const ValueKey('row:server-2'));
      await show(chat);
      await tester.pump(const Duration(milliseconds: 35));
      expect(old, findsOneWidget);
      await show(second);
      expect(old, findsNothing);
      expect(next, findsOneWidget);
      final field = find.byType(TextField);
      final rect = tester.getRect(field);
      final row = tester.element(next);
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.getRect(field), rect);
      // Typing replaces the microphone with a wider Send button. Check
      // the anchor across that change, then the whole rect as the fade ends.
      await tester.enterText(field, 'keep typing');
      await tester.pump(const Duration(milliseconds: 20));
      final typingRect = tester.getRect(field);
      expect(typingRect.topLeft, rect.topLeft);
      expect(tester.element(next), same(row));
      await tester.pump(const Duration(milliseconds: 180));
      expect(tester.getRect(field), typingRect);
      expect(tester.widget<TextField>(field).controller!.text, 'keep typing');
      await show(chat);
      expect(next, findsNothing);
      expect(old, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  OutgoingPicture photo() => OutgoingPicture(
    base64Decode(
      'R0lGODdhJQAVAIEAAMgeHgAAAAAAAAAAACwAAAAAJQAVAEAILwABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqRJkgEBADs=',
    ),
    'image/gif',
    37,
    21,
  );

  testWidgets('a picture resizes with the chat pane and keeps its mounted preview', (tester) async {
    await mount(tester);
    final state = tester.widget<ChatView>(find.byType(ChatView)).state;
    addTearDown(Pictures.instance.forget);
    Pictures.instance.put('wide', photo().bytes);
    api.messagePage = _page([saved(2, '')..picture = ChatPicture('wide', 800, 450)], read: 2);
    await watch.refresh();
    final preview = find.byType(PreviewBytes);
    Element? mounted;
    for (final width in [380.0, 520.0, 720.0, 380.0]) {
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            home: Scaffold(
              body: SizedBox(width: width, child: ChatView(state, chat, showHeader: false, showCall: false)),
            ),
          ),
        ),
      );
      await tester.pump();
      mounted ??= tester.element(preview);
      expect(tester.element(preview), same(mounted));
      expect(tester.getSize(preview).width, closeTo((width * .7).clamp(0, 400), .01));
    }
    expect(api.downloads, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, variant: layouts);

  testWidgets(
    'scrolling a mixed media history reuses previews and keeps the composer fixed',
    (tester) async {
      await mount(tester);
      final cache = Pictures.instance;
      addTearDown(cache.forget);
      final bytes = photo().bytes;
      cache.put('still', bytes);
      cache.put('clip/poster', bytes);
      final still = ChatPicture('still', 640, 480);
      final video = ChatPicture('clip', 640, 360, video: true, poster: true);
      final history = List.generate(300, (i) {
        final row = saved(i + 2, '')..picture = i.isEven ? still : video;
        if (i % 3 == 0) {
          row.more = [row.part(picture: still), row.part(picture: video)];
        }
        return row;
      });
      api.messagePage = _page(history, read: 301);
      await watch.refresh();
      await tester.pump();
      await tester.pump();
      final composer = find.byType(TextField);
      final field = tester.element(composer);
      final rect = tester.getRect(composer);
      final list = tester.widget<ChatTimeline>(find.byType(ChatTimeline));
      final controller = list.controller;
      final bottom = find.byKey(const ValueKey('row:server-301'));
      final start = tester.getRect(bottom);
      expect(find.byType(ChatVideo), findsWidgets);
      for (final offset in [520.0, 1700.0, 3800.0, 7400.0, 0.0]) {
        controller.jumpTo(offset);
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.element(composer), same(field));
        expect(tester.getRect(composer), rect);
        expect(find.byType(ChatVideoPlayer), findsNothing);
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getRect(bottom), start);
      expect(api.downloads, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'a partially failed album retries missing uploads in original order',
    (tester) async {
      addTearDown(Pictures.instance.forget);
      final send = chat.send(
        '',
        picture: photo(),
        morePictures: [photo(), photo()],
      );
      expect(api.uploads, hasLength(2));
      api.uploads[1].complete(ChatPicture('second', 37, 21));
      api.uploads[0].completeError(ApiException(400, 'failure'));
      await send;
      expect(chat.messages.single.failed, isTrue);
      final retry = chat.retry(chat.messages.single);
      expect(api.uploads, hasLength(4));
      api.uploads[3].complete(ChatPicture('third', 37, 21));
      api.uploads[2].complete(ChatPicture('first', 37, 21));
      await tester.pump();
      expect(api.postedIds.single, ['first', 'second', 'third']);
      api.posts.single.result.complete(saved(1, ''));
      await retry;
    },
  );

  testWidgets('files appear together, upload two at once and post in order', (
    tester,
  ) async {
    await mount(tester);
    final files = [
      for (var i = 0; i < 3; i++) OutgoingFile(Uint8List(20), 'file$i.txt'),
    ];
    final send = chat.send(
      '',
      file: files.first,
      followingFiles: files.sublist(1),
    );
    expect(api.files, hasLength(2));
    await tester.pump();
    final rows = [
      for (final m in chat.messages.skip(1))
        find.byKey(ValueKey('row:${m.rowId}')),
    ];
    final bounds = rows.map(tester.getRect).toList();
    ChatFile file(int i) => ChatFile('f$i', files[i].name, 20);
    api.files[1].complete((file(1), null));
    await tester.pump();
    expect(api.posts, isEmpty);
    api.files[0].complete((file(0), null));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      if (i == 2) {
        api.files[2].complete((file(2), null));
        await tester.pump();
      }
      expect(api.postedIds.last, ['f$i']);
      api.posts[i].result.complete(saved(i + 2, '')..file = file(i));
      await tester.pump();
      await tester.pump();
      expect(rows.map(tester.getRect), bounds);
    }
    await send;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'album tiles stay mounted through live confirmation without downloading the photo',
    (tester) async {
      await mount(tester);
      addTearDown(Pictures.instance.forget);
      final video = OutgoingPicture(Uint8List(12), 'video/mp4', 640, 360);
      final send = chat.send('', picture: photo(), morePictures: [video]);
      await tester.pump();
      final row = find.byKey(ValueKey('row:${chat.messages.last.rowId}'));
      final bounds = tester.getRect(row);
      final tile = tester.state(find.byType(ChatVideo));
      final a = ChatPicture('photo', 37, 21);
      final b = ChatPicture('clip', 640, 360, video: true);
      api.uploads.last.complete(b);
      api.uploads.first.complete(a);
      await tester.pump();
      final confirmed = saved(2, '', tag: api.posts.single.tag)..picture = a;
      confirmed.more = [confirmed.part(picture: b)];
      api.messagePage = _page([chat.messages.first, confirmed]);
      await watch.refresh();
      await tester.pump();
      expect(tester.state(find.byType(ChatVideo)), same(tile));
      expect(tester.getRect(row), bounds);
      expect(api.downloads, 0);
      api.posts.single.result.complete(confirmed);
      await send;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  test('a long chat shares old rows across a burst, live acknowledgments and an out-of-order POST', () async {
    api.messagePage = _page([for (var i = 1; i <= 5000; i++) _message(i)]);
    await watch.refresh();
    final pending = [for (var i = 0; i < 5; i++) chat.send('same')];
    final before = chat.messages;
    final keys = before.skip(5000).map((m) => m.rowId).toList();
    ChatMessage result(int i) => saved(5001 + i, 'same', tag: api.posts[i].tag);
    api.posts[0].result.complete(result(0));
    await pending[0];
    expect(sharedMessagePrefix(before, chat.messages), greaterThan(4800));
    expect(chat.messages.skip(5000).map((m) => m.rowId), keys);
    api.messagePage = _page([_message(5000), result(0), result(1), result(2)], more: true);
    await watch.refresh();
    expect(sharedMessagePrefix(before, chat.messages), greaterThan(4800));
    expect(chat.messages.skip(5000).map((m) => m.pending), [false, false, false, true, true]);
    for (final i in [2, 1, 4, 3]) {
      api.posts[i].result.complete(result(i));
      await pending[i];
    }
    expect(chat.messages.length, 5005);
    expect(chat.messages.skip(5000).map((m) => m.rowId), keys);
    expect(chat.messages.skip(5000).map((m) => m.seq), [5001, 5002, 5003, 5004, 5005]);
    expect(before.skip(5000).every((m) => m.pending), isTrue);
  });

  test('live confirmation matches identical sends independently, even if the POST fails later', () async {
    api.messagePage = _page([], read: 0);
    await watch.refresh();
    final a = chat.send('same');
    final b = chat.send('same');
    final ids = chat.messages.map((m) => m.rowId).toList();
    expect(api.posts.first.tag, isNot(api.posts.last.tag));
    final first = saved(1, 'same', tag: api.posts.first.tag);
    api.messagePage = _page([first]);
    await watch.refresh();
    expect(chat.messages.map((m) => m.rowId), ids);
    expect(chat.messages.map((m) => m.pending), [false, true]);
    api.posts.last.result.complete(saved(2, 'same'));
    await b;
    api.posts.first.result.completeError(ApiException(0, 'disconnected'));
    await a;
    expect(chat.messages.map((m) => m.rowId), ids);
    expect(chat.messages.map((m) => m.seq), [1, 2]);
    expect(chat.messages.any((m) => m.failed), isFalse);
  });

  test('a late pre-send refresh cannot remove a confirmed message', () async {
    api.messagePage = _page([], read: 0);
    await watch.refresh();
    api.delayed = Completer<ChannelPage>();
    final refresh = watch.refresh();
    final send = chat.send('hello');
    final key = chat.messages.single.rowId;
    api.posts.single.result.complete(saved(2, 'hello'));
    await send;
    api.delayed!.complete(_page([]));
    await refresh;
    expect(chat.messages.single.rowId, key);
    api.delayed = null;
    api.messagePage = _page([saved(2, 'hello')]);
    await watch.refresh();
    expect(chat.messages.single.rowId, key);
    api.messagePage = _page([]);
    await watch.refresh();
    expect(chat.messages, isEmpty);
  });

  ChannelChat openOther() => ChannelChat(api, 'other', channelName: 'Other', myId: 'me', myName: 'Me', live: _Watch(api));

  test('a picture still uploading when its chat closes is there when it opens again', () async {
    addTearDown(Pictures.instance.forget);
    final before = openOther();
    final send = before.send('look', picture: photo());
    before.dispose();
    final again = openOther();
    addTearDown(again.dispose);
    expect(again.messages.single.text, 'look');
    expect(again.messages.single.pending, isTrue);
    api.uploads.single.complete(ChatPicture('photo', 37, 21));
    await pumpEventQueue();
    api.posts.single.result.complete(saved(1, 'look', tag: api.posts.single.tag));
    await send;
    expect(again.messages.single.id, 'server-1');
    expect(again.messages.single.pending, isFalse);
  });

  test('a picture that fails after its chat closed can be sent again when it opens', () async {
    addTearDown(Pictures.instance.forget);
    final before = openOther();
    final send = before.send('look', picture: photo());
    before.dispose();
    api.uploads.single.completeError(ApiException(500, 'failure'));
    await send;
    final again = openOther();
    addTearDown(again.dispose);
    expect(again.messages.single.failed, isTrue);
    final retry = again.retry(again.messages.single);
    api.uploads.last.complete(ChatPicture('photo', 37, 21));
    await pumpEventQueue();
    api.posts.single.result.complete(saved(1, 'look', tag: api.posts.single.tag));
    await retry;
    expect(again.messages.single.id, 'server-1');
  });

  test('what was sent after its chat closed isn’t shown as unsent, nor what a deleted chat had', () async {
    final before = openOther();
    final send = before.send('hello');
    before.dispose();
    api.posts.single.result.complete(saved(1, 'hello', tag: api.posts.single.tag));
    await send;
    final again = openOther();
    expect(again.messages, isEmpty);
    final failing = again.send('no');
    api.posts.last.result.completeError(ApiException(400, 'refused'));
    await failing;
    again.dispose();
    ChatCache.forget('other');
    final last = openOther();
    addTearDown(last.dispose);
    expect(last.messages, isEmpty);
  });

  test('a failed post can be retried in place', () async {
    final send = chat.send('retry');
    final key = chat.messages.single.rowId;
    api.posts.single.result.completeError(ApiException(429, 'wait'));
    await send;
    expect(chat.messages.single.failed, isTrue);
    final retry = chat.retry(chat.messages.single);
    expect(api.posts.last.tag, api.posts.first.tag);
    api.posts.last.result.complete(saved(1, 'retry'));
    await retry;
    expect(chat.messages.single.rowId, key);
    expect(chat.receiptFor(chat.messages.single), 'Sent');
  });

  testWidgets('the bubble holds its position for fast and slow sends', (
    tester,
  ) async {
    await mount(tester);
    for (final slow in [false, true]) {
      final text = slow ? 'slow reply' : 'fast reply';
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pump();
      final message = chat.messages.last;
      expect(message.pending, isTrue);
      final row = find.byKey(ValueKey('row:${message.rowId}'));
      final element = tester.element(row);
      final bounds = tester.getRect(row);
      final label = find.text(text, findRichText: true);
      final top = tester.getTopLeft(label).dy;
      expect(find.text('Sending…'), findsNothing);
      await tester.pump(Duration(milliseconds: slow ? 350 : 50));
      expect(find.text('Sending…'), slow ? findsOneWidget : findsNothing);
      expect(tester.getRect(row), bounds);
      expect(tester.getTopLeft(label).dy, top);
      final confirmed = saved(slow ? 3 : 2, text, tag: api.posts.last.tag);
      if (slow) {
        api.messagePage = _page([
          ...chat.messages.where((m) => !m.pending),
          confirmed,
        ]);
        await watch.refresh();
        await tester.pump();
        expect(tester.element(row), same(element));
        expect(tester.getRect(row), bounds);
        expect(find.text('Sent'), findsOneWidget);
      }
      api.posts.last.result.complete(confirmed);
      await tester.pump(); // resolve the POST
      await tester.pump(); // render its notification
      expect(find.text('Sent'), findsOneWidget);
      expect(find.text('Sending…'), findsNothing);
      expect(tester.element(row), same(element));
      expect(tester.getRect(row), bounds);
      expect(tester.getTopLeft(label).dy, top);
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.getRect(row), bounds);
    }
    expect(api.typingUpdates, [true, true]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a plain message picks up links, tags, edits and a corrected timestamp in place', (tester) async {
    await mount(tester);
    final at = DateTime(2026, 1, 1, 9);
    Future<void> refresh(String words, {bool edited = false, bool append = false}) async {
      api.messagePage = _page([
        ChatMessage(
          id: 'plain',
          seq: 2,
          userId: 'me',
          username: 'me',
          mine: true,
          text: words,
          at: edited ? at.add(const Duration(minutes: 5)) : at,
          editedAt: edited ? at.add(const Duration(minutes: 6)) : null,
          noEmbeds: true,
        ),
        if (append) saved(3, 'Next message'),
      ]);
      await watch.refresh();
      await tester.pump();
    }

    Text label(String words) =>
        tester.widgetList<Text>(find.byType(Text)).firstWhere((w) => w.textSpan?.toPlainText() == words);
    await refresh('Good morning');
    final row = find.byKey(const ValueKey('row:plain'));
    final original = tester.element(row);
    await refresh('Good morning', append: true);
    expect(tester.element(row), same(original));
    expect(label('Good morning').textSpan!.toPlainText(), 'Good morning');
    await refresh('Hello @Me');
    List<String> taps(String words) {
      final result = <String>[];
      label(words).textSpan!.visitChildren((span) {
        if (span is TextSpan && span.recognizer != null) result.add(span.text!);
        return true;
      });
      return result;
    }

    expect(taps('Hello @Me'), ['@Me']);
    const link = 'Visit https://example.com';
    await refresh(link, edited: true);
    expect(taps(link), ['https://example.com']);
    expect(find.byWidgetPredicate((w) => w is RowTime && w.time == '09:05'), findsWidgets);
    await refresh('Edited again', edited: true);
    expect(find.text('Good morning', findRichText: true), findsNothing);
    expect(taps('Edited again'), isEmpty);
    expect(tester.element(row), same(original));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, variant: layouts);

  testWidgets('tags need a chat participant or role and replies identify the exact member', (tester) async {
    await mount(tester);
    final state = tester.widget<ChatView>(find.byType(ChatView)).state;
    state.friends = Friends([User('outside', 'Outside#9999')], [], []);
    state.group = Group(
      id: 'g',
      name: 'Group',
      isOwner: false,
      inviteCode: '',
      rooms: [],
      members: [
        User('a', 'Alice#1234'),
        User('b', 'Alice#5678'),
        User('me', 'Me#0001', roleIds: ['p']),
      ],
      roles: [Role('p', 'Android', 0, platform: 'android')],
    );
    const text = '@ALICE @Me @here @everyone @Android @Outside';
    api.messagePage = _page([
      ChatMessage(
        id: 'r',
        seq: 2,
        userId: 'a',
        username: 'Alice#1234',
        mine: false,
        text: text,
        at: DateTime(2026),
        replyTo: ReplyPreview(username: 'Alice#5678', text: 'Original'),
      ),
    ]);
    await watch.refresh();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250)); // it has slid in
    final reply = tester.widgetList<MemberName>(find.byType(MemberName)).firstWhere((w) => w.fontOf == 'Alice#5678');
    expect(reply.userId, 'b');
    final rich = tester.widgetList<RichText>(find.byType(RichText)).firstWhere((w) => w.text.toPlainText() == text);
    final highlighted = <String>[], tappable = <String>[];
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.text != null) {
        if (span.style?.backgroundColor != null) highlighted.add(span.text!);
        if (span.recognizer != null) tappable.add(span.text!);
      }
      return true;
    });
    expect(highlighted, ['@ALICE', '@Me', '@here', '@everyone', '@Android']);
    expect(tappable, ['@ALICE', '@Me']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }, variant: layouts);

  testWidgets('remote typing updates leave mounted history untouched and advance the live mark', (tester) async {
    await mount(tester);
    ChannelPage page(String mark, List<String> typing, String text) => ChannelPage.fromJson({
      'channel': {'name': 'Chat', 'kind': 'server'},
      'messages': [
        {'id': 's1', 'seq': 1, 'userId': 'friend', 'username': 'name', 'text': text, 'at': 1},
      ],
      'mark': mark,
      'typing': typing,
    });
    api.messagePage = page('1', [], 'hi');
    await watch.refresh();
    await tester.pump();
    final history = tester.widget<ChatTimeline>(find.byType(ChatTimeline));
    final messages = chat.messages;
    api.messagePage = page('2', ['friend'], 'hi');
    expect(await watch.refresh(), '2');
    await tester.pump();
    expect(chat.typing, ['friend']);
    // The typing row animates from zero height before it enters the viewport.
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('friend is typing'), findsOneWidget);
    expect(tester.widget<ChatTimeline>(find.byType(ChatTimeline)), same(history));
    expect(chat.messages, same(messages));
    api.messagePage = page('3', [], 'changed');
    await watch.refresh();
    await tester.pump();
    expect(find.text('friend is typing'), findsNothing);
    expect(chat.messages.single.text, 'changed');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('receipts update the label, cache and mark while keeping history and manual unread', (tester) async {
    await mount(tester);
    ChatCache.prefs = await SharedPreferences.getInstance();
    addTearDown(() {
      ChatCache.forget('id');
      ChatCache.prefs = null;
    });
    ChannelPage page(String mark, {int read = 1, int members = 2, int seen = 0, String text = 'hi'}) =>
        ChannelPage.fromJson({
          'channel': {'name': 'Chat', 'kind': 'server'},
          'messages': [
            {'id': 's1', 'seq': 1, 'userId': 'me', 'username': 'Me', 'mine': true, 'text': text, 'at': 1},
          ],
          'mark': mark,
          'readSeq': read,
          'members': members,
          'reads': [
            if (seen > 0) {'userId': 'f', 'username': 'Lee', 'seq': seen},
          ],
        });
    api.messagePage = page('1');
    await watch.refresh();
    await tester.pump();
    await chat.markUnread(chat.messages.single);
    await tester.pump();
    expect(find.text('Sent'), findsOneWidget);
    final history = tester.widget<ChatTimeline>(find.byType(ChatTimeline));
    final messages = chat.messages;
    api.messagePage = page('2', read: 0, seen: 1);
    expect(await watch.refresh(), '2');
    await tester.pump();
    expect(find.text('Read'), findsOneWidget);
    expect(chat.seenBy(messages.single).single.username, 'Lee');
    expect(ChannelPage.fromJson(ChatCache.read('id')!).reads.single.seq, 1);
    expect(chat.markedUnread, isTrue);
    expect(chat.openedReadSeq, 0);
    expect(api.marks, isEmpty);
    api.messagePage = page('3', read: 0, members: 3, seen: 1);
    await watch.refresh();
    await tester.pump();
    expect(find.text('Seen by Lee'), findsOneWidget);
    expect(tester.widget<ChatTimeline>(find.byType(ChatTimeline)), same(history));
    expect(chat.messages, same(messages));
    api.messagePage = page('4', read: 0, members: 3, text: 'edited');
    await watch.refresh();
    await tester.pump();
    expect(chat.messages.single.text, 'edited');
    expect(chat.reads, isEmpty);
    expect(find.text('Sent'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  }, variant: layouts);

  testWidgets('typing updates Send without rebuilding history', (tester) async {
    await mount(tester);
    final history = tester.widget<ChatTimeline>(find.byType(ChatTimeline));
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    expect(
      tester.widget<ChatTimeline>(find.byType(ChatTimeline)),
      same(history),
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Send'))
          .onPressed,
      isNotNull,
    );
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(
      tester.widget<ChatTimeline>(find.byType(ChatTimeline)),
      same(history),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    // Allow the startup headphone check to complete.
    await tester.pump(const Duration(milliseconds: 700));
  });
}
