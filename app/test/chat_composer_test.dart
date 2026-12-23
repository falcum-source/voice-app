import 'dart:async';
import 'dart:convert';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/graphics_cache.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/phone_chat_box.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Dropped extends DropItemFile {
  _Dropped(super.path, {this.bytesOnDisk = 1}) : super(name: path);
  final int bytesOnDisk;
  int reads = 0;

  @override
  Future<int> length() async => bytesOnDisk;

  @override
  Future<Uint8List> readAsBytes() async {
    reads++;
    return Uint8List.fromList([42]);
  }
}

ChannelPage _page(int start, int end, {bool more = false}) => ChannelPage.fromJson({
  'channel': {'kind': 'server', 'name': 'test'},
  'messages': [
    for (var n = start; n <= end; n++)
      {'seq': n, 'id': 'm$n', 'at': n, 'text': 'message $n', 'userId': 'ana', 'username': 'ana#1234'},
  ],
  'more': more,
  'mark': '$start/$end',
  'readSeq': 0,
});

class _Api extends Api {
  _Api() : super('https://example.test', token: 'test');

  final playerNames = <String>[];
  @override
  Future<CopsPlayer> copsPlayer(String name) async {
    playerNames.add(name);
    return CopsPlayer.fromJson({
      'name': name,
      'level': 12,
      'accountAge': 'under 2 years',
      'ranked': {'rank': 2, 'highestRank': 3},
    });
  }

  bool failEdits = false;
  bool blockWords = false;
  final deleted = <String>[];
  @override
  Future<void> deleteMessage(String messageId, {bool forEveryone = true}) async {
    deleted.add(messageId);
  }

  @override
  Future<Uint8List?> attachment(String id, {String? chatId, int? enc}) async => Uint8List.fromList([7]);
  Completer<void>? starting;
  @override
  Future<DmChat> startDm(List<String> userIds, {String? name, bool group = false}) async {
    await starting?.future;
    return DmChat(
      id: 'dm',
      isGroup: false,
      title: 'Bea',
      name: null,
      ownerId: '',
      isOwner: false,
      members: const [],
      channelId: 'dm chat',
      unread: 0,
    );
  }

  Group? server;
  int loads = 0;
  @override
  Future<(Group, String, String)> groupWhenChanged(String id, String mark) async {
    loads++;
    if (server case final server?) return (server, '', '');
    throw ApiException(503, 'Server is offline.');
  }

  ChannelPage? latest;
  Completer<ChannelPage>? older;
  final beforeSeqs = <int>[];
  final replyIds = <String?>[];
  final edits = <String>[];
  Completer<void>? saving;
  final uploads = <(String, String)>[];
  final sent = <(String, String)>[];
  Completer<void>? uploading;

  @override
  Future<(ChatFile?, ChatVoice?)> uploadFile(String channelId, OutgoingFile file) async {
    uploads.add((channelId, file.name));
    await uploading?.future;
    return (ChatFile(file.name, file.name, file.bytes.length), null);
  }

  @override
  Future<ChatMessage> sendMessage(
    String channelId,
    String text, {
    String? replyTo,
    String? pictureId,
    List<String> morePictureIds = const [],
    bool forwarded = false,
    bool replyPing = true,
    String? storyId,
    String? fallback,
    String? sendTag,
  }) async {
    replyIds.add(replyTo);
    sent.add((channelId, text));
    if (blockWords) throw ApiException(400, 'That message has a word this server doesn’t allow. Warning issued.');
    return ChatMessage(
      id: 'sent${sent.length}',
      seq: sent.length + 1,
      userId: 'me',
      username: 'me#0001',
      mine: true,
      text: text,
      at: DateTime.now(),
    );
  }

  @override
  Future<void> editMessage(String messageId, String text, {required String channelId}) async {
    edits.add(text);
    if (failEdits) throw ApiException(503, 'Try again.');
    await saving?.future;
  }

  final storyRequests = <String>[];
  @override
  Future<Uint8List?> storyImage(String id, {void Function(String?)? readLayers}) async {
    storyRequests.add(id);
    return base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
  }

  @override
  Future<void> viewStory(String id) async {}
  @override
  Future<void> setTyping(String channelId, bool typing) async {}
  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) =>
      Completer<Map<String, String?>>().future;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async {
    if (before == null) return latest ?? await Completer<ChannelPage>().future;
    beforeSeqs.add(before);
    return older?.future ?? Future.value(_page(1, before - 1));
  }

  @override
  Future<void> markRead(String channelId, int seq) async {}
}

class _Chat {
  _Chat(this.tester, this.state, this.api);
  final WidgetTester tester;
  final AppState state;
  final _Api api;
  double textScale = 1;
  final field = find.byType(TextField);
  String get input => tester.widget<TextField>(field).controller!.text;
  Map<String, dynamic> get drafts => jsonDecode(state.prefs.getString('chatDrafts') ?? '{}') as Map<String, dynamic>;

  ScrollController get scroll =>
      tester.widgetList<ListView>(find.byType(ListView)).firstWhere((list) => list.reverse).controller!;

  Future<void> open(String id, {ChannelPage? page, bool reuseView = false}) async {
    api.latest = page;
    state.openChannel(TextChannel(id, 'test'));
    final chat = state.chat!
      ..loaded = page == null
      ..messages = [
        ChatMessage(
          id: 'm',
          seq: 1,
          userId: 'me',
          username: 'me#0001',
          mine: true,
          text: 'Original',
          at: DateTime.now(),
        ),
      ];
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: ChatView(state, chat, key: reuseView ? null : ValueKey(chat.channelId), showHeader: false),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> action(String name) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('Original', findRichText: true).first));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.byTooltip(name));
    await mouse.removePointer();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> attachFiles([List<DropItemFile>? items]) async {
    final target = tester.widget<DropTarget>(find.byType(DropTarget));
    target.onDragDone!(
      DropDoneDetails(
        files:
            items ??
            [
              for (final name in ['a.txt', 'b.txt'])
                DropItemFile.fromData(Uint8List.fromList([42]), name: name, path: name),
            ],
        localPosition: Offset.zero,
        globalPosition: Offset.zero,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  const phones = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
  void check(
    String name,
    Future<void> Function(WidgetTester, _Chat) test, {
    bool phone = false,
    Map<String, Object> initial = const {},
  }) {
    testWidgets(name, (tester) async {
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
      SharedPreferences.setMockInitialValues(initial);
      addTearDown(tester.view.reset);
      if (phone) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
      }
      final api = _Api();
      final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
      ChatCache.prefs = state.prefs;
      final view = _Chat(tester, state, api)..textScale = phone ? 1.5 : 1;
      try {
        await view.open(name);
        await test(tester, view);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        state.closeChannel();
        ChatCache.prefs = null;
        await tester.pump(const Duration(seconds: 4));
      }
    }, variant: phone ? phones : TargetPlatformVariant.only(TargetPlatform.windows));
  }

  check('the Critical Ops switch enables sharing a crosshair without posting the command', (tester, view) async {
    const code =
        'EWi4W2vKQ9JOq5k6Q6ane3xOoD7IwrkQ9STCCTtgLbpJxFF8T9aHm5ES2cQ5tDSb2mwxLtV5HkBZ1KMRRgJ8N4HdkvXlRO39LhCTo';
    view.state.setCopsEnabled(true);
    await tester.enterText(view.field, '/crosshair $code');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(view.api.sent.single.$2, code);
    expect(find.text('Copy code'), findsOneWidget);
  });

  check('disabled game commands stay private and enabled search accepts full names', (tester, view) async {
    for (final draft in ['/search Two Words', '/crosshair private']) {
      await tester.enterText(view.field, draft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(view.input, draft);
      expect(view.api.sent, isEmpty);
      expect(view.api.playerNames, isEmpty);
    }
    view.state.setCopsEnabled(true);
    await tester.enterText(view.field, '/');
    await tester.pumpAndSettle();
    expect(find.text('Look up a player privately from any chat.'), findsOneWidget);
    expect(find.text('Share crosshair codes and see previews in chat.'), findsOneWidget);
    view.state.setCopsEnabled(false);
    await tester.enterText(view.field, '/c');
    await tester.pumpAndSettle();
    expect(find.text('Share crosshair codes and see previews in chat.'), findsNothing);
    view.state.setCopsEnabled(true);
    await tester.enterText(view.field, '/search Two Words');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(view.api.playerNames, ['Two Words']);
    expect(find.textContaining('Account under 2 years'), findsOneWidget);
    expect(find.text('Bronze (best Silver)'), findsOneWidget);
    expect(view.api.sent, isEmpty);
  });

  check('a story reply shows the story it answers, opens it, and says when it’s gone', (tester, view) async {
    Story story(String id) => Story({
      'id': id,
      'author': 'ari',
      'username': 'Ari#0001',
      'expires': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    ChatMessage reply(String text, {bool mine = true}) => ChatMessage.fromJson({
      'id': 'reply-$text',
      'seq': 2,
      'userId': mine ? 'me' : 'ari',
      'username': mine ? 'me#0001' : 'Ari#0001',
      'mine': mine,
      'text': 'Story reply\n$text',
      'at': DateTime.now().millisecondsSinceEpoch,
      'storyId': 'second',
    });
    view.state
      ..stories = [story('first'), story('second')]
      ..storiesLoaded = true;
    view.state.chat!.messages = [reply('Nice!')];
    view.state.notifyListeners();
    view.state.chat!.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('You replied to their story'), findsOneWidget);
    expect(find.textContaining('Story reply', findRichText: true), findsNothing);
    expect(find.textContaining('Nice!', findRichText: true), findsOneWidget);
    expect(view.api.storyRequests, ['second']);
    // It opens on the story that was answered, not on the first one.
    await tester.tap(find.bySemanticsLabel('Open the story'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Send message'), findsOneWidget);
    expect(view.api.storyRequests, ['second', 'second']);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    view.state.stories = [story('first')];
    view.state.chat!.messages = [reply('Hey', mine: false)];
    view.state.notifyListeners();
    view.state.chat!.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Replied to your story'), findsOneWidget);
    expect(find.text('Story no longer available'), findsOneWidget);
    expect(find.bySemanticsLabel('Open the story'), findsNothing);
  });

  check('emoji suggestions ignore a stationary mouse when filtering', (tester, view) async {
    view.state.emojiHistory = ['🙃', '🚄', '💠'];
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);

    Future<void> type(String text) async {
      await tester.enterText(view.field, text);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await type(':si');
    await mouse.moveTo(tester.getCenter(find.text(':bullettrain_side:')));
    await tester.pump();
    await type(':sid'); // The second row is now well below the pointer.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(view.input, '🙃');

    await type(':si'); // The list grows back under the parked pointer.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(view.input, '🙃');

    await type(':sid');
    await mouse.moveTo(tester.getCenter(find.text(':bullettrain_side:')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(view.input, '🚄');
  });

  for (final change in ['none', 'dialog', 'upload']) {
    check('forward a file with account change at $change', (tester, view) async {
      view.state.dms = [
        DmChat(
          id: 'dm',
          isGroup: true,
          title: 'The other chat',
          name: 'Group',
          ownerId: 'ana',
          isOwner: false,
          members: [],
          channelId: 'other',
          unread: 0,
        ),
      ];
      final message = ChatMessage(
        id: 'm',
        seq: 1,
        userId: 'me',
        username: 'me#0001',
        mine: true,
        text: 'Original',
        at: DateTime.now(),
        file: ChatFile('file1', 'example.txt', 1),
      );
      view.state.chat!.messages = [message];
      view.state.chat!.notifyListeners();
      await tester.pump();
      await view.action('Forward');
      if (change == 'dialog') view.api.token = 'new';
      view.api.uploading = Completer<void>();
      await tester.tap(find.text('The other chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(view.api.uploads, change == 'dialog' ? isEmpty : [('other', 'example.txt')]);
      if (change == 'upload') view.api.token = 'new';
      view.api.uploading!.complete();
      await tester.pump();
      expect(view.api.sent, change == 'none' ? [('other', 'Original')] : isEmpty);
    });
  }

  check('a delete confirmation from the previous account is ignored', (tester, view) async {
    await view.action('Delete');
    view.api.token = 'new';
    await tester.tap(find.text('Delete for me'));
    await tester.pump();
    expect(view.api.deleted, isEmpty);
  });

  for (final phone in [true, false]) {
    check('chat tabs fit and a server that failed to load is recoverable', (tester, view) async {
      final state = view.state;
      state.groups = [GroupSummary('working', 'An example server', false)];
      final place = ChatBoxPlace();
      final size = phone ? const Size(296, 380) : const Size(420, 640);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!,
            ),
            home: Material(
              child: Center(
                child: PhoneChatBox(
                  size: size,
                  place: place,
                  small: false,
                  onMinimize: () {},
                  onRestore: () {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tap(find.bySemanticsLabel('Servers'));
      await tester.pump();
      expect(place.servers, isTrue);
      await tester.tap(find.text('An example server'));
      await tester.pump();
      expect(view.api.loads, 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(view.api.loads, 2);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pump();
      expect(place.serverId, isNull);
      await tester.tap(find.bySemanticsLabel('Messages'));
      await tester.pump();
      expect(place.servers, isFalse);
      expect(tester.takeException(), isNull);
    }, phone: phone);
  }

  check('a narrow DM leaves room for its title and keeps every action available', (tester, view) async {
    final state = view.state;
    final dm = DmChat(
      id: 'chat',
      isGroup: false,
      title: 'desktopqa',
      name: null,
      ownerId: 'me',
      isOwner: true,
      members: [state.user!, User('sender', 'desktopqa#0001')],
      channelId: 'messages',
      unread: 1,
    );
    state.dms = [dm];
    state.openDmChat(dm);
    state.chat!.loaded = true;
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.5)),
            child: child!,
          ),
          home: ChatScreen(state, state.chat!),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Call desktopqa'), findsOneWidget);
    expect(tester.getSize(find.text('desktopqa').first).width, greaterThan(80));
    await tester.tap(find.byTooltip('More chat options'));
    await tester.pumpAndSettle();
    for (final item in ['Pinned messages', 'Search messages', 'Profile']) {
      expect(find.text(item), findsOneWidget);
    }
    await tester.tapAt(const Offset(20, 440));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(view.field).decoration?.hintMaxLines, 1);
  }, phone: true);

  check('edit a blocked reply and retry without losing the draft', (tester, view) async {
    final chat = view.state.chat!;
    view.api.blockWords = true;
    await chat.send(
      'Blocked reply',
      replyTo: chat.messages.single,
      file: OutgoingFile(Uint8List.fromList([42]), 'note.txt'),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(view.field, 'Other draft');

    for (final text in ['Blocked reply', 'Still blocked']) {
      await tester.tap(find.textContaining('Tap to edit.'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit and try again'));
      await tester.pumpAndSettle();
      expect(view.input, text);
      view.api.blockWords = text == 'Blocked reply';
      await tester.enterText(view.field, view.api.blockWords ? 'Still blocked' : 'Revised reply');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(view.input, 'Other draft');
      expect(chat.messages, hasLength(2));
    }
    expect(view.api.replyIds, ['m', 'm', 'm']);
    expect(view.api.uploads, [(chat.channelId, 'note.txt')]);
    expect(view.api.edits, isEmpty);
    expect(chat.messages.last.text, 'Revised reply');
    expect(chat.messages.last.failed, isFalse);
  });

  check('send a corrected message on a phone', (tester, view) async {
    final chat = view.state.chat!;
    view.api.blockWords = true;
    await chat.send('Blocked');
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Tap to edit.'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit and try again'));
    await tester.pumpAndSettle();
    expect(view.input, 'Blocked');
    view.api.blockWords = false;
    await tester.enterText(view.field, 'Corrected');
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(chat.messages.last.text, 'Corrected');
    expect(chat.messages.last.failed, isFalse);
  }, phone: true);

  check('cancel edit', (tester, view) async {
    await tester.enterText(view.field, 'Unsent draft');
    await view.action('Edit');
    expect(view.input, 'Original');
    expect(view.drafts['me/cancel edit']?['text'], 'Unsent draft');
    await tester.enterText(view.field, 'Changed');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(view.input, 'Unsent draft');
    expect(view.api.edits, isEmpty);
  });

  check('save edit', (tester, view) async {
    await tester.enterText(view.field, 'Unsent draft');
    await view.action('Edit');
    await tester.enterText(view.field, 'Updated');
    view.api.saving = Completer<void>();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    view.api.saving!.complete();
    await tester.pump();
    expect(view.input, 'Unsent draft');
    expect(view.api.edits, ['Updated']);
    expect(view.state.chat!.messages.single.text, 'Updated');
  });

  check('failed edit', (tester, view) async {
    await view.action('Edit');
    await tester.enterText(view.field, 'Please keep this');
    view.api.failEdits = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.input, 'Please keep this');
    expect(view.state.chat!.messages.single.text, 'Original');
    view.api.failEdits = false;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.api.edits, ['Please keep this', 'Please keep this']);
    expect(view.input, isEmpty);
  });

  check('emptied edit deletes the message after asking', (tester, view) async {
    await tester.enterText(view.field, 'Unsent draft');
    await view.action('Edit');
    await tester.enterText(view.field, '   ');
    await tester.pump();
    expect(find.text('Delete'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Delete this message?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // Still editing: nothing deleted or saved.
    expect(view.api.deleted, isEmpty);
    expect(view.api.edits, isEmpty);
    expect(find.text('Editing message'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete for everyone'));
    await tester.pumpAndSettle();
    expect(view.api.deleted, ['m']);
    expect(view.api.edits, isEmpty);
    expect(view.state.chat!.messages, isEmpty);
    expect(view.input, 'Unsent draft');
  });

  check('emptied edit on a phone deletes with the send button', (tester, view) async {
    await view.action('Edit');
    await tester.enterText(view.field, '');
    await tester.pump();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete for everyone'));
    await tester.pumpAndSettle();
    expect(view.api.deleted, ['m']);
    expect(view.state.chat!.messages, isEmpty);
  }, phone: true);

  check('switch while editing', (tester, view) async {
    await tester.enterText(view.field, 'Keep this draft');
    await view.action('Edit');
    await tester.enterText(view.field, 'Edit this one');
    await view.open('other');
    expect(view.input, isEmpty);
    await tester.enterText(view.field, 'Different draft');
    await view.open('switch while editing');
    expect(view.input, 'Keep this draft');
    await view.open('other');
    expect(view.input, 'Different draft');
  });

  check('background draft', (tester, view) async {
    await tester.enterText(view.field, 'Last character');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(view.drafts['me/background draft']?['text'], 'Last character');
  });

  check('choosing Reply while editing restores the draft', (tester, view) async {
    await tester.enterText(view.field, 'Actual reply');
    await view.action('Edit');
    await tester.enterText(view.field, 'Not my reply');
    await view.action('Reply');
    expect(view.input, 'Actual reply');
    expect(find.text('Replying to yourself'), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pump();
    expect(view.input, 'Actual reply');
  });

  check('phone picker expands by tap and collapses by dragging', (tester, view) async {
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Pictures, files, emojis and GIFs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emoji'));
    await tester.pumpAndSettle();
    final expand = find.bySemanticsLabel('Expand picker');
    final collapse = find.bySemanticsLabel('Collapse picker');
    final initial = tester.getCenter(expand).dy;
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(tester.getCenter(collapse).dy, lessThan(initial - 100));
    await tester.drag(collapse, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(tester.getCenter(expand).dy, closeTo(initial, 1));
  }, phone: true);

  check('only visible composer controls are announced', (tester, view) async {
    expect(find.bySemanticsLabel('Send pictures, videos, files or a poll'), findsOneWidget);
    expect(find.bySemanticsLabel('GIFs'), findsOneWidget);
    expect(find.bySemanticsLabel('Emojis'), findsOneWidget);
    expect(find.byTooltip('Newest messages'), findsNothing);
  });

  check('ignore history arriving after a chat was closed', (tester, view) async {
    await view.open('restored', page: _page(1, 60));
    view.scroll.jumpTo(820);
    await tester.pump();
    await view.open('another');
    view.api.older = Completer();
    await view.open('restored', page: _page(50, 100, more: true));
    expect(view.api.beforeSeqs, [50]);
    await view.open('third');
    view.api.older!.complete(_page(1, 49));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(view.scroll.offset, 0);
  });

  check(
    'a saved reply is recovered from the previous page after a restart',
    (tester, view) async {
      await view.open('cold', page: _page(50, 100, more: true));
      await tester.pumpAndSettle();
      expect(view.input, 'A reply');
      expect(view.api.beforeSeqs, [50]);
      expect(find.textContaining('Replying to '), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(view.api.sent, [('cold', 'A reply')]);
      expect(view.api.replyIds, ['m47']);
    },
    initial: {
      'chatDrafts': jsonEncode({
        'me/cold': {'text': 'A reply', 'reply': 'm47', 'ping': false},
      }),
    },
  );

  check(
    'saved replies stay unsent while offline and retry at their original position',
    (tester, view) async {
      view.api.older = Completer();
      await view.open('older', page: _page(500, 550, more: true));
      expect(view.api.beforeSeqs, [48]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      view.api.older!.completeError(ApiException(503, 'Disconnected'));
      await tester.pumpAndSettle();
      expect(view.input, 'Keep this reply');
      expect(find.byTooltip('Retry restoring reply'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(view.api.sent, isEmpty);
      view.api.older = null;
      await tester.tap(find.byTooltip('Retry restoring reply'));
      await tester.pumpAndSettle();
      expect(view.api.beforeSeqs, [48, 48]);
      expect(find.text('OFF'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(view.api.replyIds, ['m47']);
    },
    initial: {
      'chatDrafts': jsonEncode({
        'me/older': {'text': 'Keep this reply', 'reply': 'm47', 'seq': 47, 'ping': false},
      }),
    },
  );

  check(
    'a late reply lookup cannot replace the composer in a different chat',
    (tester, view) async {
      view.api.older = Completer();
      await view.open('recover', page: _page(50, 100, more: true), reuseView: true);
      expect(view.api.beforeSeqs, [48]);
      await view.open('different', reuseView: true);
      await tester.enterText(view.field, 'Another chat');
      view.api.older!.complete(_page(1, 47));
      await tester.pump();
      expect(view.input, 'Another chat');
      expect(find.textContaining('Replying to '), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(view.api.replyIds, [null]);
      expect(view.drafts['me/recover']['reply'], 'm47');
    },
    initial: {
      'chatDrafts': jsonEncode({
        'me/recover': {'text': 'Keep', 'reply': 'm47', 'seq': 47},
      }),
    },
  );

  check('a delayed Windows paste does not read the clipboard into the next chat', (tester, view) async {
    final files = Completer<List<String>>();
    final requests = <String>[];
    var textReads = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        textReads++;
        return {'text': ''};
      }
      return null;
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('pasteboard'), (call) async {
      requests.add(call.method);
      if (call.method == 'files') return files.future;
      return null;
    });
    await view.open('paste', reuseView: true);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(requests, ['files']);
    await view.open('different', reuseView: true);
    final alreadyRead = textReads;
    files.complete([]);
    await tester.pump();
    expect(textReads, alreadyRead);
    expect(requests, ['files']);
    expect(view.input, isEmpty);
  });

  check('keep the unread jump available when history fails', (tester, view) async {
    view.api.older = Completer();
    await view.open('unread', page: _page(50, 100, more: true));
    await tester.tap(find.text('Jump'));
    await tester.pump();
    expect(view.api.beforeSeqs, [50]);
    view.api.older!.completeError(ApiException(503, 'Disconnected'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(view.scroll.offset, 0);
    expect(find.text('Jump'), findsOneWidget);
    view.api.older = null;
    await tester.tap(find.text('Jump'));
    await tester.pumpAndSettle();
    expect(view.api.beforeSeqs, [50, 50]);
    expect(view.scroll.offset, greaterThan(100));
    expect(find.text('Jump'), findsNothing);
  });

  check('the drop limit prevents unnecessary disk reads', (tester, view) async {
    final huge = _Dropped('huge.txt', bytesOnDisk: 26 * 1024 * 1024);
    final files = [for (var i = 0; i < 13; i++) _Dropped('file$i.txt')];
    await view.attachFiles([huge, ...files]);
    expect(huge.reads, 0);
    expect(files.take(10).every((file) => file.reads == 1), isTrue);
    expect(files.skip(10).every((file) => file.reads == 0), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.api.uploads.map((pair) => pair.$2), files.take(10).map((file) => file.name));
  });

  check('every action of a held message can be reached with the phone on its side', phone: true, (tester, view) async {
    tester.view.physicalSize = const Size(568, 320);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Original', findRichText: true));
    await tester.pumpAndSettle();
    // The message is still the right way up, under the reactions and over its actions.
    final lifted = find.text('Original', findRichText: true).last;
    expect(tester.getBottomLeft(lifted).dy, greaterThan(tester.getTopLeft(lifted).dy));
    expect(tester.getTopLeft(find.byTooltip('More emoji')).dy, greaterThanOrEqualTo(0));
    expect(find.text('Reply').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(find.text('Reply')).dy, greaterThan(tester.getBottomLeft(lifted).dy));
    await tester.drag(find.text('Reply'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('Delete')).dy, lessThan(320));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(view.input, 'Original');
  });

  check('Skia may keep more while the chat behind a held message is blurred', (tester, view) async {
    GraphicsCache.start();
    final normal = GraphicsCache.limit!;
    await tester.longPress(find.text('Original', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsWidgets);
    expect(GraphicsCache.limit, greaterThan(normal));
    await tester.tapAt(const Offset(5, 300));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(GraphicsCache.limit, normal);
  });

  check('holding your own poll doesn’t offer Edit, which the server refuses', phone: true, (tester, view) async {
    tester.view.physicalSize = const Size(600, 900);
    view.state.chat!.messages = [
      ChatMessage.fromJson({
        'id': 'poll',
        'seq': 2,
        'userId': 'me',
        'username': 'me#0001',
        'mine': true,
        'text': 'Which map?',
        'at': DateTime.now().millisecondsSinceEpoch,
        'poll': {
          'question': 'Which map?',
          'options': [
            {'text': 'Port', 'votes': 0},
            {'text': 'Canals', 'votes': 0},
          ],
        },
      }),
    ];
    view.state.chat!.appealed(view.state.chat!.messages.single); // shows the change
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Which map?', findRichText: true).last);
    await tester.pumpAndSettle();
    expect(find.text('Forward'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
  });

  check('an open list of reactions takes in one that arrives', (tester, view) async {
    final chat = view.state.chat!;
    // As a refresh does: a new object for the same message.
    void arrives(List<String> users) {
      chat.messages = [
        ChatMessage.fromJson({
          'id': 'm',
          'seq': 1,
          'userId': 'me',
          'username': 'me#0001',
          'mine': true,
          'text': 'Original',
          'at': DateTime.now().millisecondsSinceEpoch,
          'reactions': [
            {'emoji': '👍', 'users': users},
          ],
        }),
      ];
      chat.appealed(chat.messages.single); // shows the change
    }

    arrives(['ana#1234']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('👍').last, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('ana', findRichText: true), findsOneWidget);
    arrives(['ana#1234', 'ben#1234']);
    await tester.pumpAndSettle();
    expect(find.textContaining('ben', findRichText: true), findsOneWidget);
  });

  check('picking a friend to forward to twice leaves the chat open', (tester, view) async {
    view.state.friends = Friends([User('bea', 'bea#1234', displayName: 'Bea')], [], []);
    view.api.starting = Completer();
    await view.action('Forward');
    await tester.tap(find.text('Bea'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Bea'));
    view.api.starting!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Forward to…'), findsNothing);
    expect(find.byType(ChatView), findsOneWidget);
    expect(view.api.sent.single, ('dm chat', 'Original'));
  });

  check('a friend to forward to is found by the name shown', (tester, view) async {
    view.state.friends = Friends([User('bea', 'purple_fox#1234', displayName: 'Bea')], [], []);
    await view.action('Forward');
    final search = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    for (final typed in ['bea', 'purple']) {
      await tester.enterText(search, typed);
      await tester.pump();
      expect(find.widgetWithText(ListTile, 'Bea'), findsOneWidget, reason: typed);
    }
  });

  check('channels that take no messages aren’t offered to forward to', (tester, view) async {
    view.api.server = Group.fromJson({
      'id': 's',
      'name': 'Squad',
      'inviteCode': 'abc',
      'rooms': <Object>[],
      'members': <Object>[],
      'channels': [
        for (final kind in ['text', 'announcement', 'tickets', 'guess', 'com', 'com-ticket', 'com-report'])
          {'id': 'c-$kind', 'name': 'a-$kind', 'kind': kind, 'canSend': true},
      ],
    });
    view.state.groups = [GroupSummary('s', 'Squad', true)];
    await view.action('Forward');
    final offered = [
      for (final e in find.descendant(of: find.byType(ListTile), matching: find.textContaining('a-')).evaluate())
        (e.widget as Text).data,
    ];
    expect(offered, ['a-text', 'a-announcement', 'a-com-report']);
  });

  check('Enter puts in the word being composed before it sends', (tester, view) async {
    await tester.showKeyboard(view.field);
    const words = TextEditingValue(text: 'にほん', selection: TextSelection.collapsed(offset: 3));
    tester.testTextInput.updateEditingValue(words.copyWith(composing: const TextRange(start: 0, end: 3)));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.api.sent, isEmpty);
    tester.testTextInput.updateEditingValue(words);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.api.sent.single.$2, 'にほん');
  });

  check('words too long for the server stay in the box', (tester, view) async {
    final words = '${'a' * 1000}${'😀' * 900}'; // 1900 as the box counts, 2800 as the server does
    await tester.enterText(view.field, words);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.api.sent, isEmpty);
    expect(view.input, words);
    expect(find.text('Messages can be up to 2000 characters.'), findsOneWidget);
    await tester.enterText(view.field, 'a' * 2000);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.api.sent, hasLength(1));
  });

  check('answering a join line stops an edit first', (tester, view) async {
    await tester.enterText(view.field, 'Draft');
    view.state.chat!.messages = [
      ...view.state.chat!.messages,
      ChatMessage.fromJson({
        'id': 'joined',
        'seq': 2,
        'kind': 'join',
        'userId': 'ana',
        'username': 'ana#1234',
        'text': 'ana joined the server.',
        'at': DateTime.now().millisecondsSinceEpoch,
      }),
    ];
    await view.action('Edit');
    expect(view.input, 'Original');
    await tester.tap(find.descendant(of: find.byType(IconButton), matching: find.byIcon(Icons.reply_rounded)).last);
    await tester.pump();
    // The draft is back, not the text of the message that was being edited.
    expect(view.input, 'Draft');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.api.edits, isEmpty);
    expect(view.api.sent.single.$2, 'Draft');
    expect(view.api.replyIds, ['joined']);
  });

  check('upload batch', (tester, view) async {
    await view.attachFiles();
    await tester.enterText(view.field, 'Caption');
    await view.action('Edit');
    await tester.enterText(view.field, 'Changed');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.input, 'Caption');
    expect(view.api.uploads, isEmpty);
    view.api.uploading = Completer<void>();
    await tester.tap(find.text('Send'));
    await tester.pump();
    // Two small uploads can overlap, but their posts still have to wait in order.
    expect(view.api.uploads, [('upload batch', 'a.txt'), ('upload batch', 'b.txt')]);
    expect(view.api.sent, isEmpty);
    expect(view.drafts['me/upload batch'], isNull);
    await view.open('other chat');
    view.api.uploading!.complete();
    await tester.pump();
    expect(view.api.uploads, [('upload batch', 'a.txt'), ('upload batch', 'b.txt')]);
    expect(view.api.sent, [('upload batch', 'Caption'), ('upload batch', '')]);
  });

  check('stop batch on logout', (tester, view) async {
    await view.attachFiles([
      for (final name in ['a.txt', 'b.txt', 'c.txt'])
        DropItemFile.fromData(Uint8List.fromList([42]), name: name, path: name),
    ]);
    view.api.uploading = Completer<void>();
    await tester.tap(find.text('Send'));
    await tester.pump();
    view.api.token = null;
    view.api.uploading!.complete();
    await tester.pump();
    expect(view.api.uploads, [('stop batch on logout', 'a.txt'), ('stop batch on logout', 'b.txt')]);
    expect(view.api.sent, isEmpty);
  });

  check('the send control stays reachable with a landscape keyboard and large text', (tester, view) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.viewInsets = const FakeViewPadding(bottom: 168);
    await tester.pump();
    await tester.enterText(view.field, List.filled(8, 'A line of text').join('\n'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final send = find.text('Send');
    expect(tester.getBottomRight(send).dy, lessThanOrEqualTo(152));
    expect(tester.getTopLeft(view.field).dy, greaterThanOrEqualTo(0));
    await tester.tap(send);
    await tester.pump();
    expect(view.api.sent, hasLength(1));
    expect(view.input, isEmpty);
  }, phone: true);

  check('phone keyboards insert a newline and send only on an explicit tap', (tester, view) async {
    tester.view.viewInsets = const FakeViewPadding(bottom: 252);
    await tester.pump();
    await tester.enterText(view.field, 'Hello\nfrom my phone');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(view.api.sent, isEmpty);
    expect(view.input, contains('Hello\nfrom my phone'));
    expect(tester.getBottomRight(find.text('Send')).dy, lessThanOrEqualTo(316));
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(view.api.sent.single.$2, 'Hello\nfrom my phone');
    expect(view.input, isEmpty);
    expect(find.bySemanticsLabel('Hold to record a voice message'), findsOneWidget);
  }, phone: true);
}
