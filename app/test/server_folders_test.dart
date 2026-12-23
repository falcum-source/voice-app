import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:destinova/api.dart' show Api, GroupSummary;
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/server_folders.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart' show showFolderSettings;
import 'package:destinova/ui/theme.dart' show buildTheme;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<GroupSummary> servers(List<String> ids) => [for (final id in ids) GroupSummary(id, id.toUpperCase(), false)];

/// The list as words: `a [b c] d` (a folder in brackets).
String shown(ServerLayout l, List<GroupSummary> groups) => l
    .arrange(groups)
    .map((e) => e.folder == null ? e.server.id : '[${e.servers.map((g) => g.id).join(' ')}]')
    .join(' ');

class _Api extends Api {
  _Api() : super('http://localhost:1');
  final saving = Completer<String>();
  bool asked = false;
  @override
  Future<String> setFolderPicture(String folderId, Uint8List bytes, String type) {
    asked = true;
    return saving.future;
  }

  @override
  Future<Uint8List?> folderPicture(String folderId) async => null;
}

void main() {
  final groups = servers(['a', 'b', 'c', 'd']);

  test('servers not placed yet come at the top, newest first', () {
    expect(shown(ServerLayout(), groups), 'd c b a');
    expect(shown(ServerLayout(['c', 'gone', 'a']), groups), 'd b c a');
  });

  test('dropping a server onto another makes a folder there; onto a folder adds it', () {
    var l = ServerLayout(['a', 'b', 'c', 'd']).moved(groups, 'd', const DropOnto('b'))!;
    expect(shown(l, groups), 'a [b d] c');
    final id = l.items.whereType<ServerFolder>().single.id;
    l = l.moved(groups, 'a', DropOnto(ServerLayout.folderKey(id)))!;
    expect(shown(l, groups), '[b d a] c');
  });

  test('moving servers beside others, in and out of folders', () {
    var l = ServerLayout(['a', 'b', 'c', 'd']).moved(groups, 'c', const DropOnto('a'))!; // [a c] b d
    expect(shown(l, groups), '[a c] b d');
    l = l.moved(groups, 'd', const DropBeside('a'))!; // into the folder, before a
    expect(shown(l, groups), '[d a c] b');
    l = l.moved(groups, 'c', const DropBeside('b', after: true))!;
    expect(shown(l, groups), '[d a] b c');
    l = l.moved(groups, 'd', const DropBeside('c', after: true))!;
    l = l.moved(groups, 'a', const DropBeside('b'))!; // the folder is empty now: gone
    expect(shown(l, groups), 'a b c d');
    expect(l.items.whereType<ServerFolder>(), isEmpty);
  });

  test('folders move but never go in folders', () {
    var l = ServerLayout(['a', 'b', 'c', 'd']).moved(groups, 'b', const DropOnto('a'))!; // [a b] c d
    final key = ServerLayout.folderKey(l.items.whereType<ServerFolder>().single.id);
    expect(l.moved(groups, key, const DropOnto('c')), isNull);
    l = l.moved(groups, key, const DropBeside('d', after: true))!;
    expect(shown(l, groups), 'c d [a b]');
  });

  test('a folder is saved and read back, and taking it away leaves its servers in its place', () {
    var l = ServerLayout(['a', 'b', 'c', 'd']).moved(groups, 'c', const DropOnto('b'))!;
    final f = l.items.whereType<ServerFolder>().single
      ..name = 'Games'
      ..color = 0x3498DB
      ..open = true;
    final back = ServerLayout.fromJson(l.toJson());
    final g = back.folder(f.id)!;
    expect((g.name, g.color, g.open), ('Games', 0x3498DB, true));
    expect(g.servers, ['b', 'c']);
    l = back.withoutFolder(f.id)!;
    expect(shown(l, groups), 'a b c d');
  });

  testWidgets('a folder changed while the list arrives from another device keeps the change', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'))
      ..groups = groups
      ..serverLayout = ServerLayout([
        ServerFolder(id: 'f1', name: 'Games', servers: ['a', 'b']),
        'c',
      ]);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('home'))));
    Future<void> open() async {
      showFolderSettings(tester.element(find.text('home')), state, state.serverLayout.folder('f1')!);
      await tester.pumpAndSettle();
    }

    await open();
    state.settingsSync.applyServerFolders([
      'c',
      {'id': 'f1', 'name': 'Playing', 'servers': ['a', 'b', 'd']},
    ]);
    await tester.tap(find.byTooltip('#e74c3c'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(state.serverLayout.toJson(), [
      'c',
      {'id': 'f1', 'name': 'Playing', 'color': 0xe74c3c, 'servers': ['a', 'b', 'd']},
    ]);

    await open();
    await tester.enterText(find.byType(TextField), 'Friends');
    state.settingsSync.applyServerFolders([
      {'id': 'f1', 'name': 'Playing', 'open': true, 'servers': ['a', 'b', 'd']},
    ]);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(state.serverLayout.folder('f1')!.name, 'Friends');
    expect(state.serverLayout.folder('f1')!.open, isTrue);
    await tester.pump(const Duration(seconds: 1)); // (the voice side's start-up timer)
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets('a picture sent up while the list arrives from another device is the folder’s in that list', (tester) async {
    final folder = Directory.systemTemp.createTempSync('folder_test');
    addTearDown(() => folder.deleteSync(recursive: true));
    final picture = File('${folder.path}/dot.png')..writeAsBytesSync(img.encodePng(img.Image(width: 8, height: 8)));
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (call) async => picture.path,
    );
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..groups = groups
      ..serverLayout = ServerLayout([
        ServerFolder(id: 'f1', name: 'Games', servers: ['a', 'b']),
        'c',
      ]);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: Text('home'))),
      ),
    );
    showFolderSettings(tester.element(find.text('home')), state, state.serverLayout.folder('f1')!);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload'));
    final last = DateTime.now().add(const Duration(minutes: 1));
    while (!api.asked) {
      if (DateTime.now().isAfter(last)) fail('not in time');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 5));
    }
    state.settingsSync.applyServerFolders([
      'c',
      {'id': 'f1', 'name': 'Playing', 'servers': ['a', 'b', 'd']},
    ]);
    api.saving.complete('new');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(state.serverLayout.folder('f1')!.picture, 'new');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1)); // (the voice side's start-up timer)
    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
}
