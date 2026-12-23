import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/save_soon.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // What reaches the settings file, which Windows writes whole each time.
  final saved = <String, Object?>{};
  final writes = <String>[];

  setUp(() {
    saved.clear();
    writes.clear();
    const channel = MethodChannel('plugins.flutter.io/shared_preferences');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method.startsWith('getAll')) return {...saved};
      final key = (call.arguments['key'] as String).replaceFirst('flutter.', '');
      writes.add(key);
      call.method == 'remove' ? saved.remove(key) : saved[key] = call.arguments['value'];
      return true;
    });
    SharedPreferences.resetStatic();
  });

  testWidgets('dragging a look slider saves once, where it ended', (tester) async {
    final look = Appearance.instance;
    await look.load();
    addTearDown(look.reset);
    final sliders = <String, void Function(double)>{
      'glassLevel': look.setGlassLevel,
      'glassBlur': look.setGlassBlur,
      'glassDarkness': look.setGlassDarkness,
      'snowSpeed': look.setSnowSpeed,
      'snowAmount': look.setSnowAmount,
      'snowSize': look.setSnowSize,
      'textScale': look.setTextScale,
    };
    for (final MapEntry(key: name, value: move) in sliders.entries) {
      writes.clear();
      for (var i = 1; i <= 20; i++) {
        move(.8 + i / 100);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(writes, isEmpty, reason: name);
      await tester.pump(const Duration(milliseconds: 300));
      expect(writes, ['appearance.$name']);
      expect(saved['appearance.$name'], 1);
    }
    expect(look.glassLevel, 1);
  });

  testWidgets('going back to the usual look drops a save still waiting', (tester) async {
    final look = Appearance.instance;
    await look.load();
    look.setGlassLevel(.9);
    look.setSnowSize(2);
    look.reset();
    await tester.pump(const Duration(seconds: 1));
    expect(saved.keys.where((k) => k.startsWith('appearance.')), isEmpty);
    expect(look.glassLevel, .5);
  });

  testWidgets('a volume still waiting is saved at once when the app closes', (tester) async {
    final state = AppState(await SharedPreferences.getInstance(), Api('https://example.test'));
    addTearDown(state.dispose);
    for (var i = 1; i <= 20; i++) {
      saveSoon('soundboardVolume', () => state.prefs.setDouble('soundboardVolume', i / 40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(writes, isEmpty);
    unawaited(state.prepareForExit());
    await tester.pump();
    expect(writes, ['soundboardVolume']);
    expect(saved['soundboardVolume'], .5);
    await tester.pump(const Duration(seconds: 1));
    expect(writes, hasLength(1));
  });
}
