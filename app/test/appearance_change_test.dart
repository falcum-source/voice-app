// What a change in Settings → Appearance costs and shows: a colour blends from the old to the new, anything else is
// there in one frame, and what the app shows then is what it would show with all of it made anew.
import 'dart:async' show unawaited;

import 'package:destinova/ui/font_choices.dart' show appFontFamily;
import 'package:destinova/ui/home_screen.dart' show HomeScreen, openChannel;
import 'package:destinova/ui/settings_screen.dart' show AppearanceSettings;
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

final _look = Appearance.instance;

/// Everything a theme says, without which button colour it is by its place in memory.
String _said(ThemeData theme) =>
    theme.toDiagnosticsNode(style: DiagnosticsTreeStyle.sparse).toStringDeep().replaceAll(RegExp('#[0-9a-f]{5}'), '');

/// A theme made now, whatever was kept.
ThemeData _anew() {
  final font = appFontFamily;
  appFontFamily = 'another';
  buildTheme();
  appFontFamily = font;
  return buildTheme();
}

/// Every setting there: what it changes, to something else than it is with a new app.
final _settings = <String, void Function()>{
  'the accent': () => _look.setAccent(const Color(0xFFEE3377)),
  'a season': () => _look.setSeason('winter'),
  'frosted glass': () => _look.setFrosted(true),
  'how clear the glass is': () => _look.setGlassLevel(.9),
  'how dark the glass is': () => _look.setGlassDarkness(.8),
  'how blurred it is': () => _look.setGlassBlur(.9),
  'the text size': () => _look.setTextScale(1.2),
  'the font': () => _look.setAppFont('system'),
  'the highlight': () => _look.setHighlight('theme'),
  'the highlight’s own colours': () => _look.setHighlightColors(from: 0x00FF00, to: 0x0000FF),
  'the sounds': () => _look.setSeasonSounds('christmas'),
  'moving pictures': () => _look.setAlwaysAnimate(true),
  'effects behind other windows': () => _look.setEffectsOnlyInFront(false),
  'snow': () => _look.setSnow(true),
  'its speed': () => _look.setSnowSpeed(2),
  'its amount': () => _look.setSnowAmount(2),
  'its size': () => _look.setSnowSize(2),
  'its quality': () => _look.setSnowQuality('high'),
  'its pile': () => _look.setSnowPile(false),
  'its sweeping': () => _look.setSnowSweep(false),
  'its pause': () => _look.setSnowPauseSharing(false),
  'all of it back': _look.reset,
};
const _coloured = {'the accent', 'a season', 'frosted glass', 'how clear the glass is', 'the font', 'all of it back'};

void main() {
  setUp(_look.reset);
  tearDown(_look.reset);

  test('the theme is the same one until something in it changes', () {
    for (final platform in [TargetPlatform.windows, TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      _look.reset();
      expect(buildTheme().platform, platform);
      for (final MapEntry(key: what, value: change) in _settings.entries) {
        final before = buildTheme();
        expect(buildTheme(), same(before));
        change();
        final after = buildTheme();
        expect(identical(after, before), !_coloured.contains(what), reason: '$what on $platform');
        expect(after.colorScheme.primary, _look.accentColor);
        expect(_said(after), _said(_anew()), reason: '$what on $platform');
      }
    }
  });

  const phone = Size(390, 844), pc = Size(1440, 900);
  for (final (name, platform, size) in const [
    ('a phone', TargetPlatform.iOS, phone),
    ('a PC', TargetPlatform.windows, pc),
  ]) {
    testWidgets('on $name only another colour or font takes more than one frame', (tester) async {
      await withHome(tester, HomeServer(), whole: true, size: size, (state) async {
        for (final MapEntry(key: what, value: change) in _settings.entries) {
          if (_coloured.contains(what) && what != 'the accent' && what != 'the font') continue; // (these stand for them)
          await frames(tester); // (what the one before it still moved)
          change();
          final built = [for (var i = 0; i < 40; i++) await _frame(tester, i)];
          final [first, ...after] = built;
          expect(first, greaterThan(500), reason: what);
          if (_coloured.contains(what)) {
            // (a fifth of a second at 120 Hz)
            expect(after.where((n) => n > first / 4), hasLength(inInclusiveRange(23, 26)), reason: what);
          } else {
            expect(after, everyElement(0), reason: what);
          }
        }
      });
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('a new colour blends in, whatever else is changed on the way', (tester) async {
    await withHome(tester, HomeServer(), whole: true, size: phone, (state) async {
      Color now() => Theme.of(tester.element(find.byType(HomeScreen))).colorScheme.primary;
      const to = Color(0xFFEE3377);
      final from = now();
      _look.setAccent(to);
      for (var i = 0; i < 30; i++) {
        await tester.pump(Duration(milliseconds: i == 0 ? 0 : 10));
        final shown = Color.lerp(from, to, Motion.resize.transform((i / 20).clamp(0, 1)))!;
        for (final (a, b) in [(now().r, shown.r), (now().g, shown.g), (now().b, shown.b)]) {
          expect(a, closeTo(b, .001), reason: 'after ${i * 10} ms');
        }
        if (i == 8) _look.setSnowSpeed(2);
      }
      expect(now(), to);
    });
  });

  for (final glass in [false, true]) {
    testWidgets('what isn’t a colour is there at once, also under an open page (${glass ? 'glass' : 'solid'})', (tester) async {
      final server = HomeServer();
      server.withIt['m18'] = {'text': 'hello @person0 there', 'mentionsMe': true, 'mentions': ['person0']};
      _look.setFrosted(glass);
      await withHome(tester, server, whole: true, size: phone, (state) async {
        openChannel(tester.element(find.byType(HomeScreen)), state, state.group!.channels.first);
        await frames(tester, 20);
        Future<Uint8List> picture() async {
          final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
          return (await tester.runAsync(() async {
            final image = await layer.toImage(Offset.zero & phone);
            final data = await image.toByteData();
            image.dispose();
            return data!.buffer.asUint8List();
          }))!;
        }

        for (final what in ['the text size', 'the highlight', 'the highlight’s own colours']) {
          final before = await picture(), nav = tester.state<NavigatorState>(find.byType(Navigator).first);
          unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const AppearanceSettings())));
          await frames(tester, 20);
          _settings[what]!();
          await tester.pump();
          nav.pop();
          await frames(tester, 20);
          final after = await picture();
          expect(listEquals(after, before), isFalse, reason: '$what changes something in the chat');
          // The same again with another theme, which builds everything that shows any of it.
          _anew();
          _settings[what]!();
          await frames(tester, 20);
          expect(listEquals(after, await picture()), isTrue, reason: what);
        }
      });
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}

/// How many widgets the frame builds that comes 8.3 ms after the one before ([i] 0: at once).
Future<int> _frame(WidgetTester tester, int i) async {
  final counts = await built({}, () => tester.pump(Duration(microseconds: i == 0 ? 0 : 8333)));
  return counts.values.fold<int>(0, (a, b) => a + b);
}
