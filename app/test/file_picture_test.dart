// A picture sent as a file (+ → File) shows in the chat like any picture, not as a file to download.
import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/attachments_view.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://example.test', token: 'test');
  final files = <String, Uint8List?>{};
  final loads = <String>[];

  @override
  Future<(Uint8List?, bool)> picturePreview(ChatPicture picture, int width) async => (await this.picture(picture), false);
  @override
  Future<Uint8List?> picture(ChatPicture picture) async {
    loads.add(picture.id);
    return files[picture.id];
  }

  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) =>
      Completer<Map<String, String?>>().future;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) => Completer<ChannelPage>().future;
  @override
  Future<void> markRead(String channelId, int seq) async {}
  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async => (null, null, false);
}

Uint8List _png(int width, int height) => img.encodePng(img.Image(width: width, height: height));

/// A PNG's header saying it's [side] pixels each way, with nothing after it.
Uint8List _hugePng(int side) {
  final bytes = _png(1, 1);
  ByteData.sublistView(bytes)
    ..setUint32(16, side)
    ..setUint32(20, side);
  return bytes;
}

void main() {
  test('only pictures are shown, whatever a file is called', () {
    final png = _png(300, 200);
    final sending = OutgoingFile(png, 'fps umele.PNG').picture!;
    expect((sending.type, sending.width, sending.height), ('image/png', 300, 200));
    expect(OutgoingFile(png, 'report.pdf').picture, isNull);
    expect(OutgoingFile(utf8.encode('not a picture at all, only words'), 'a.png').picture, isNull);
    expect(OutgoingFile(_hugePng(30000), 'bomb.png').picture, isNull);
    expect(ChatFile('1', 'report.pdf', 100).picture, isNull);
    expect(ChatFile('1', 'big.png', maxShownFileBytes + 1).picture, isNull);
    final sent = ChatFile.fromJson({'id': '1', 'name': 'a.jpg', 'size': 128, 'enc': 2, 'chat': 'c', 'width': 30, 'height': 20});
    expect((sent.picture!.width, sent.picture!.height, sent.picture!.enc, sent.picture!.chatId), (30, 20, 2, 'c'));
  });

  late _Api api;
  Future<AppState> open(WidgetTester tester, List<ChatMessage> messages) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    state.openChannel(TextChannel('channel', 'test'));
    state.chat!
      ..loaded = true
      ..messages = messages;
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: ChatView(state, state.chat!, showHeader: false)),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    return state;
  }

  Future<void> close(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.closeChannel();
    await tester.pump(const Duration(seconds: 4));
  }

  ChatMessage message(String id, {String name = 'fps umele.png', String text = '', int width = 0, int height = 0}) =>
      ChatMessage(
        id: id,
        seq: 1,
        userId: 'ana',
        username: 'ana#1234',
        mine: false,
        text: text,
        at: DateTime.now(),
        file: ChatFile(id, name, 1400000, width: width, height: height),
      );

  setUp(() {
    api = _Api();
    Pictures.instance.forget();
  });

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('a sent one shows as the picture, at its own shape', (tester) async {
    api.files['old'] = _png(300, 200);
    final state = await open(tester, [message('old')]);
    expect(find.byType(ChatFileCard), findsNothing);
    expect(find.text('fps umele.png'), findsNothing);
    // Its size wasn't known before it was loaded.
    expect(tester.getSize(find.byType(PreviewBytes)), const Size(300, 200));
    expect(find.descendant(of: find.byType(PreviewBytes), matching: find.byType(Image)), findsOneWidget);
    expect(api.loads, ['old']);
    await close(tester, state);
  }, variant: windows);

  testWidgets('its place is its own size from the start when the server says it', (tester) async {
    final state = await open(tester, [message('gone', width: 200, height: 100)]);
    // It's gone: its card says what it was.
    expect(find.byType(ChatFileCard), findsOneWidget);
    await close(tester, state);
    api.files['here'] = _png(200, 100);
    final again = await open(tester, [message('here', width: 200, height: 100)]);
    expect(tester.getSize(find.byType(PreviewBytes)), const Size(200, 100));
    expect(find.byType(ChatFileCard), findsNothing);
    await close(tester, again);
  }, variant: windows);

  testWidgets('a file that only says it is a picture stays a file, and so do other files', (tester) async {
    api.files['fake'] = utf8.encode('<script>not a picture</script>');
    api.files['bomb'] = _hugePng(30000);
    final state = await open(tester, [message('fake'), message('bomb', width: 20, height: 20), message('doc', name: 'report.pdf')]);
    expect(find.byType(ChatFileCard), findsNWidgets(3));
    expect(api.loads, isNot(contains('doc')));
    await close(tester, state);
  }, variant: windows);

  testWidgets('one sent with only an emoji still shows', (tester) async {
    api.files['smile'] = _png(300, 200);
    final state = await open(tester, [message('smile', text: '😂'), message('doc', name: 'report.pdf', text: '😂')]);
    expect(find.byType(PreviewBytes), findsOneWidget);
    expect(find.text('report.pdf'), findsOneWidget);
    await close(tester, state);
  }, variant: windows);

  testWidgets('your own shows while it is sent', (tester) async {
    final png = _png(300, 200);
    final sending = ChatMessage(
      id: 'pending-1',
      seq: 0,
      userId: 'me',
      username: 'me#0001',
      mine: true,
      text: '',
      at: DateTime.now(),
      pending: true,
      outgoingFile: OutgoingFile(png, 'fps umele.png'),
    );
    final state = await open(tester, [sending]);
    expect(find.byType(ChatFileCard), findsNothing);
    expect(tester.getSize(find.byType(PreviewBytes)), const Size(300, 200));
    expect(api.loads, isEmpty);
    await close(tester, state);
  }, variant: windows);
}
