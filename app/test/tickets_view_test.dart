// Tickets: writing a reply while the last one is still going out, and the list on a narrow phone.
import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/ticket_pictures.dart';
import 'package:destinova/ui/tickets_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

class _Api extends Api {
  _Api() : super('http://test', token: 'test');
  final uploads = <Completer<void>>[];
  final sent = <(String, List<String>)>[];

  @override
  Future<TicketList> tickets(String channelId) async => TicketList(
    [
      Ticket(
        id: 't',
        number: 1234,
        kind: 'x',
        kindName: 'Ideas for the server and app', // (up to 30 letters)
        title: 'It’s broken',
        status: 'in_progress',
        authorId: 'a',
        authorName: 'alex#0001',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        pictureCount: 2,
        videoCount: 1,
        replies: 12,
      ),
    ],
    canOpen: true,
    canManage: false,
  );

  @override
  Future<TicketDetail> ticket(String ticketId) async => TicketDetail(
    Ticket(
      id: ticketId,
      number: 1,
      kind: 'bug',
      title: 'It’s broken',
      body: 'Really',
      status: 'open',
      authorId: 'a',
      authorName: 'alex#0001',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      channelId: 'c',
    ),
    const [],
    canReply: true,
    canManage: false,
    mine: false,
  );

  @override
  Future<ChatPicture> uploadPicture(String channelId, OutgoingPicture picture) async {
    final n = uploads.length;
    uploads.add(Completer<void>());
    await uploads[n].future;
    return ChatPicture('p$n', picture.width, picture.height);
  }

  @override
  Future<void> replyToTicket(
    String ticketId,
    String text, {
    List<String> pictureIds = const [],
    List<String> videoIds = const [],
  }) async => sent.add((text, pictureIds));
}

class _State extends Fake implements AppState {
  @override
  final _Api api = _Api();
}

class _Chat extends ChangeNotifier implements ChannelChat {
  @override
  String get channelId => 'c';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('a ticket with a long type, pictures and replies fits a narrow phone', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    final chat = _Chat();
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: TicketsView(_State(), chat)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('It’s broken'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('what’s written and added while a reply is sent stays for the next one', (tester) async {
    final state = _State();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: TicketScreen(state, 't'),
      ),
    );
    await tester.pump();
    final draft = tester.widget<TicketPictureListener>(find.byType(TicketPictureListener)).draft;
    OutgoingPicture picture() => OutgoingPicture(img.encodePng(img.Image(width: 4, height: 4)), 'image/png', 4, 4);
    final field = find.byType(TextField);
    Future<void> send() async {
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
    }

    draft.added.add(picture());
    await tester.enterText(field, 'Same here');
    await send();
    expect(state.api.uploads, hasLength(1));
    // Still uploading: more words, and another picture.
    await tester.enterText(field, 'Same here and on my phone');
    final next = picture();
    draft.added.add(next);
    state.api.uploads[0].complete();
    await tester.pump();
    await tester.pump();
    expect(state.api.sent, hasLength(1));
    expect(state.api.sent.single.$1, 'Same here');
    expect(state.api.sent.single.$2, ['p0']);
    expect(find.text('and on my phone'), findsOneWidget);
    expect(draft.added, [next]);

    await send();
    state.api.uploads[1].complete();
    await tester.pump();
    await tester.pump();
    expect(state.api.sent.last.$2, ['p1']);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(draft.added, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 8));
  });
}
