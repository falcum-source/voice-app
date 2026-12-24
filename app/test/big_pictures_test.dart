// A GIF too big to go up is refused from its first bytes, before a phone needs the memory for all of it.
@TestOn('vm')
library;

import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart' show mostForSquareGif, squareGif;
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/pictures.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/media_to_send.dart';
import 'package:destinova/ui/report_dialog.dart';
import 'package:destinova/ui/server_settings.dart';
import 'package:destinova/ui/theme.dart' show buildTheme;
import 'package:destinova/ui/ticket_pictures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A file that may be looked at, but not read: anything else done with it fails.
class _Unread implements File {
  _Unread(this._real);
  final File _real;

  @override
  String get path => _real.path;
  @override
  Directory get parent => _real.parent;
  @override
  Future<int> length() => _real.length();
  @override
  Stream<List<int>> openRead([int? start, int? end]) {
    if ((start, end) != (0, 12)) throw StateError('$path was read');
    return _real.openRead(start, end);
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) => _real.open(); // how openRead reads
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('$path: ${invocation.memberName}');
}

final class _Files extends IOOverrides {
  @override
  File createFile(String path) => path.endsWith('unread.gif') ? _Unread(super.createFile(path)) : super.createFile(path);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const picker = MethodChannel('plugins.flutter.io/image_picker');
  final messenger = binding.defaultBinaryMessenger;
  const tooBig = 'That picture is too big (20 MB at most).';

  late Directory folder;
  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('big-pictures-');
    messenger.setMockMethodCallHandler(paths, (_) async => folder.path);
  });
  tearDownAll(() => folder.delete(recursive: true));
  setUp(() => IOOverrides.global = _Files());
  tearDown(() {
    IOOverrides.global = null;
    messenger.setMockMethodCallHandler(picker, null);
  });

  final gif = img.encodeGif(img.Image(width: 40, height: 30)..addFrame(img.Image(width: 40, height: 30)));

  /// A file of [length] bytes that starts with [start], the rest nothing (and nothing on the disk).
  File file(String name, List<int> start, int length) {
    final made = File('${folder.path}/$name');
    Directory(made.parent.path).createSync(recursive: true);
    // Not through [_Files]: that one can't be written.
    IOOverrides.global = null;
    File(made.path).openSync(mode: FileMode.write)
      ..writeFromSync(start)
      ..truncateSync(length)
      ..closeSync();
    IOOverrides.global = _Files();
    return made;
  }

  Matcher refused(String message) =>
      throwsA(isA<ApiException>().having((e) => (e.status, e.message), 'message', (413, message)));

  test('a GIF bigger than one that can be sent is refused without reading it', () async {
    for (final length in [maxPictureBytes + 1, 200 << 20, maxVideoBytes]) {
      final big = file('unread.gif', gif, length);
      await expectLater(fileToSend(XFile(big.path)), refused(tooBig));
      expect(await readPicture(XFile(big.path)), isNull);
    }
    // What it says is what it said once it was read.
    await expectLater(preparePicture(Uint8List(maxPictureBytes + 1)..setAll(0, gif)), refused(tooBig));
    // Bigger than any file that can be sent.
    final long = file('unread.gif', gif, maxVideoBytes + 1);
    await expectLater(fileToSend(XFile(long.path)), refused('Videos can be up to 250 MB.'));
  });

  test('everything else that big goes, or is refused, as it was', () async {
    // The biggest GIF there can be, as it is.
    final most = await fileToSend(XFile(file('most.gif', gif, maxPictureBytes).path));
    expect((most.type, most.width, most.height, most.length), ('image/gif', 40, 30, maxPictureBytes));
    // A picture of another kind is made smaller, whatever its name says.
    const over = maxPictureBytes + 1;
    final png = img.encodePng(img.Image(width: 40, height: 30));
    final small = await fileToSend(XFile(file('picture.gif', png, over).path));
    expect((small.type, small.width, small.height), ('image/png', 40, 30));
    expect(small.length, lessThan(10000));
    // A video.
    final movie = [0, 0, 0, 16, ...'ftypisom'.codeUnits, ...List.filled(40, 0)];
    final video = await fileToSend(XFile(file('clip.mp4', movie, over).path));
    expect((video.type, video.length), ('video/mp4', over));
    video.discard();
    // Not a picture at all, and a GIF that's nothing but its name.
    await expectLater(
      fileToSend(XFile(file('notes.png', 'notes'.codeUnits, over).path)),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', 'Choose a PNG, JPEG, WebP, GIF or BMP picture.')),
    );
    await expectLater(
      fileToSend(XFile(file('nothing.gif', 'GIF89a'.codeUnits, over).path)),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', 'That picture couldn’t be opened.')),
    );
  });

  test('a GIF for an icon isn’t read when no part of it could be small enough', () async {
    for (final maxMb in [1, 5]) {
      final most = mostForSquareGif(maxMb);
      expect(await readPicture(XFile(file('unread.gif', gif, most + 1).path), most: most), isNull);
      // Taken apart, or not: that one is too big for squareGif whatever its size.
      for (final side in [8, 256]) {
        await expectLater(
          squareGif(Uint8List(most + 1)..setAll(0, gif), size: side, maxMb: maxMb, tooBig: 'too big'),
          throwsA('too big'),
        );
      }
      expect((await readPicture(XFile(file('icon.gif', gif, most).path), most: most))!.length, most);
    }
  });

  testWidgets('each place says what it said', (tester) async {
    SharedPreferences.setMockInitialValues({});
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    final state = AppState(await SharedPreferences.getInstance(), Api('http://test', token: 'test'))
      ..user = User('me', 'me#0001');
    addTearDown(state.dispose);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: SizedBox())),
      ),
    );
    final context = tester.element(find.byType(SizedBox).first);
    final big = file('unread.gif', gif, 200 << 20);
    messenger.setMockMethodCallHandler(picker, (call) async => call.method == 'pickImage' ? big.path : [big.path]);
    Future<void> says(String words) async {
      for (final until = DateTime.now().add(const Duration(minutes: 1)); find.text(words).evaluate().isEmpty;) {
        if (DateTime.now().isAfter(until)) fail('“$words” isn’t said');
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(seconds: 10)); // on to the next one
      await tester.pumpAndSettle();
      expect(find.text(words), findsNothing);
    }

    final draft = TicketPictureDraft();
    addTearDown(draft.dispose);
    draft.pick(context).ignore();
    await says(tooBig);
    expect(draft.added, isEmpty);

    Object? icon = 'none yet';
    var picked = 0;
    pickServerPicture(context, size: 256, maxMb: 5, picked: () => picked++).then((r) => icon = r).ignore();
    await says('That GIF is too big. It can be up to 5 MB.');
    expect((icon, picked), (null, 1));

    editRole(
      context,
      group: Group(id: 'g', name: 'S', isOwner: true, ownerId: 'me', inviteCode: 'x', rooms: [], channels: [], members: []),
    ).ignore();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Picture'));
    await tester.tap(find.text('Picture'));
    await says('That GIF is too big. Role icons can be up to 1 MB.');
    Navigator.pop(context);
    await tester.pumpAndSettle();

    askReport(context, title: 'Report').ignore();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add screenshots'));
    await tester.tap(find.text('Add screenshots'));
    await says(tooBig);
    expect(find.text('Add screenshots'), findsOneWidget); // none was added
  });
}
