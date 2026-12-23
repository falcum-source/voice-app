// People who are offline show faded in the member list. Their rows are see-through part by part, which has to look as when
// each row was seen through as a whole.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:destinova/api.dart' show User;
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/theme.dart' show Appearance;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart' show Opacity;
import 'package:flutter_test/flutter_test.dart';

import 'home_server.dart';

void main() {
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final file in Directory('assets/fonts').listSync().whereType<File>()) {
      if (file.path.endsWith('.ttf')) inter.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await inter.load();
  });
  tearDown(() => MembersView.wholeRows = false);

  /// Everything a row can show, all offline. The last six can't be faded part by part, nor can the one with an emoji.
  const names = [
    'Player One', 'ana', 'Tyler 77', 'KIRYU', 'William', 'Ömer Çağrı', 'Zoë K/D 2.4', 'Yuta (mobile)', 'x-X-Sniper-X-x',
    'a name that is far too long to fit beside the picture of someone in this list on any phone at all', //
    'coffee', '__ghost__', 'Hélène Naïve', '日本語', 'Иван', 'two colours',
  ];
  HomeServer people() {
    final server = HomeServer(members: names.length + 1);
    (server.group['roles'] as List).cast<Json>()
      ..first['color'] = 0x33aaff
      ..add({'id': 'two', 'name': 'Two', 'color': 0xff5f6d, 'color2': 0xffc371, 'auto': false, 'permissions': <String>[]});
    for (final (i, name) in names.indexed) {
      server.member('u${i + 1}').addAll({
        'status': 'offline',
        'displayName': name,
        'roleIds': [if (name == 'two colours') 'two' else if (i.isEven) 'red'],
        if (i % 3 == 1) 'customStatus': {'text': 'Back at 9, or so', 'emoji': i == 4 ? '🎮' : null},
      });
    }
    return server;
  }

  Future<ByteData> picture(WidgetTester tester) async {
    final view = tester.binding.renderViews.first;
    // ignore: invalid_use_of_protected_member
    final layer = view.layer! as OffsetLayer;
    return (await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!;
    }))!;
  }

  /// The see-through layers on screen: how big what's in each is.
  List<Size> seeThrough(WidgetTester tester) => [
    for (final element in find.byWidgetPredicate((w) => w is Opacity && w.opacity > 0 && w.opacity < 1).evaluate())
      (element.renderObject! as RenderBox).size,
  ];

  for (final (name, size, ratio, frosted) in [
    ('on a phone', const Size(430, 1100), 3.0, false),
    ('on a phone with frosted glass', const Size(430, 1100), 3.0, true),
    ('on an Android phone', const Size(412, 1100), 2.625, false),
    ('beside the chat on a tablet', const Size(1366, 1024), 2.0, false),
  ]) {
    testWidgets('someone offline looks the same $name', (tester) async {
      final server = people();
      await withHome(tester, server, size: size, (state) async {
        tester.view
          ..devicePixelRatio = ratio
          ..physicalSize = size * ratio;
        Appearance.instance.setFrosted(frosted);
        state.blocked = [User('u9', 'person9#1009')];
        addTearDown(() => Appearance.instance.setFrosted(false));
        await frames(tester);
        if (size.width < 1000) openMembersPage(tester.element(find.byType(HomeScreen)), state);
        await frames(tester);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        for (final hovered in [null, 'ana']) {
          if (hovered != null) {
            final row = find.descendant(of: find.byType(MembersView), matching: find.text(hovered));
            await mouse.moveTo(tester.getCenter(row));
          }
          await frames(tester);
          final now = await picture(tester), layers = seeThrough(tester);
          MembersView.wholeRows = true;
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          state.notifyListeners();
          await frames(tester);
          final whole = await picture(tester), before = seeThrough(tester);
          MembersView.wholeRows = false;
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          state.notifyListeners();
          await frames(tester);

          var most = 0, drawn = 0;
          for (var i = 0; i < whole.lengthInBytes; i++) {
            final by = (whole.getUint8(i) - now.getUint8(i)).abs();
            if (by > most) most = by;
            if (whole.getUint8(i) != whole.getUint8(i % 4)) drawn++;
          }
          expect(drawn, greaterThan(10000), reason: 'there is something to compare');
          expect(find.text('Blocked'), findsOneWidget);
          expect(most, lessThanOrEqualTo(2), reason: hovered);
          expect(before.where((s) => s.width > 100), hasLength(names.length));
          expect(layers.where((s) => s.width > 100), hasLength(7));
          expect(layers.where((s) => s.width < 40), hasLength(names.length - 7));
        }
      });
    }, variant: TargetPlatformVariant.only(name.contains('Android') ? TargetPlatform.android : TargetPlatform.iOS));
  }
}
