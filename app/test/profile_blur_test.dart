// With a see-through look, a profile card blurs what's behind it. The card that opens up out of your own bar fades in, and
// its blur has to come in with it: a blur inside a fade sees nothing until that's over, so the card changed its look in
// one frame as its opening ended.
import 'dart:async';
import 'dart:math' as math;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/profile_card.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api(this.style) : super('http://test', token: 'first');
  final String? style;

  @override
  Future<Profile> profile(String userId, {String? serverId}) async => Profile(
    look: ProfileLook(bio: 'Ranked most evenings', cardStyle: style),
    user: _friend,
    joinedAt: DateTime(2023),
    mutualServers: [],
    mutualFriends: [],
    friend: 'friends',
    blocked: false,
  );
}

final _friend = User('friend', 'Ari#0001', status: 'online');

/// What's behind the card: rows with sharp edges, over a dark or a bright page.
class _Rows extends CustomPainter {
  const _Rows(this.bright);
  final bool bright;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bright ? const Color(0xFFE8D8B0) : const Color(0xFF14161B));
    for (var y = 0.0; y < size.height; y += 24) {
      final paint = Paint()..color = bright ? const Color(0xFF2060C0) : const Color(0xFFD0D4DC);
      canvas.drawRect(Rect.fromLTWH(20, y, 60 + (y * 7) % 300, 10), paint);
    }
  }

  @override
  bool shouldRepaint(_Rows old) => false;
}

void main() {
  const area = Rect.fromLTWH(20, 400, 420, 440); // the card is in it all the way

  for (final (name, style, bright) in [
    ('over a dark page', null, false),
    ('over a bright one', null, true),
    ('with a frame', 'mix_plain_neon_fire', false),
  ]) {
    testWidgets('the card above its bar gains its blur as it fades in, $name', (tester) async {
      for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(name),
          (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
        );
      }
      SharedPreferences.setMockInitialValues({});
      Appearance.instance.setFrosted(true);
      addTearDown(() => Appearance.instance.setFrosted(false));
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState(await SharedPreferences.getInstance(), _Api(style))..user = User('me', 'me#0001');
      addTearDown(state.dispose);
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: CustomPaint(painter: _Rows(bright), child: const SizedBox.expand(child: Text('open'))),
        ),
      ));
      // The rest of the profile is there before it opens: it doesn't grow on the way.
      await state.profileCards.load(_friend.id, null);

      Future<Uint8List> picture() async => (await tester.runAsync(() async {
        final layer = RendererBinding.instance.renderViews.single.debugLayer! as OffsetLayer;
        final image = await layer.toImage(area);
        final bytes = await image.toByteData();
        image.dispose();
        return bytes!.buffer.asUint8List();
      }))!;
      double apart(Uint8List a, Uint8List b) {
        var sum = 0;
        for (var i = 0; i < a.length; i++) {
          sum += (a[i] - b[i]).abs();
        }
        return sum / (a.length * 3 / 4); // (of the three colours: all of it is solid)
      }

      final context = tester.element(find.text('open'));
      unawaited(showProfile(context, state, _friend, above: const Rect.fromLTWH(50, 840, 200, 50)));
      await tester.pump();
      final before = await picture();
      final frames = [before];
      for (var i = 0; i < 28; i++) {
        await tester.pump(const Duration(microseconds: 8333));
        frames.add(await picture());
      }
      final steps = [for (var i = 1; i < frames.length; i++) apart(frames[i], frames[i - 1])];
      // A frame's step is never more than a little larger than the one before it: nothing comes in at once.
      for (var i = 12; i < steps.length; i++) {
        expect(steps[i], lessThan(steps.sublist(i - 3, i).reduce(math.max) * 1.5 + .6), reason: 'frame ${i + 1}');
      }

      Navigator.of(context).pop();
      await tester.pump();
      final closing = [frames.last];
      for (var i = 0; i < 28; i++) {
        await tester.pump(const Duration(microseconds: 8333));
        closing.add(await picture());
      }
      final back = [for (var i = 1; i < closing.length; i++) apart(closing[i], closing[i - 1])];
      expect(back.first, lessThan(back.sublist(1, 4).reduce(math.max) * 1.4), reason: 'nor does it go at once');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 2)); // The desktop's audio check, and what a card keeps for a while.
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
}
