// The cursor sets on Windows: "Moving cursors" switched off with the pointer still on the switch. With the app's own
// binding (the cursors come in between it and the engine), so in real time.
import 'dart:ui' as ui;

import 'package:destinova/ui/cursors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The cursors shown, by name; nothing goes to the engine.
final _shown = <String>[];

class _Engine implements BinaryMessenger {
  @override
  Future<ByteData?>? send(String channel, ByteData? message) async {
    if (channel != SystemChannels.mouseCursor.name) return null;
    final call = const StandardMethodCodec().decodeMethodCall(message);
    if (call.method == 'setCustomCursor/windows') _shown.add((call.arguments as Map)['name'] as String);
    return const StandardMethodCodec().encodeSuccessEnvelope(null);
  }

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, ui.PlatformMessageResponseCallback? callback) async {}

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}
}

class _Base extends WidgetsFlutterBinding {
  @override
  BinaryMessenger createBinaryMessenger() => _Engine();
}

class _Binding extends _Base with CursorStyleBinding {}

void main() {
  test('a cursor stops moving as soon as that’s switched off', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    _Binding();
    final style = CursorStyle.instance;
    addTearDown(() => style.pick('system'));
    Future<void> over(String kind) =>
        SystemChannels.mouseCursor.invokeMethod<void>('activateSystemCursor', {'device': 1, 'kind': kind});
    Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

    // Over something to click, with a set whose hand moves.
    await over('click');
    style.pick('ribbon');
    for (var i = 0; i < 100 && _shown.toSet().length < 2; i++) {
      await wait(100);
    }
    expect(_shown.toSet(), hasLength(2));

    style.setMoving(false);
    _shown.clear();
    await wait(2000);
    expect(_shown, isEmpty);
  });
}
