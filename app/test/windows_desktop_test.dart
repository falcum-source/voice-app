import 'dart:async';

import 'package:destinova/alerts.dart';
import 'package:destinova/api.dart';
import 'package:destinova/desktop.dart';
import 'package:destinova/ui/game_overlay.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('destinova/desktop');

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('a failed or delayed full screen request cannot hide the title bar on a window', (tester) async {
    Desktop.isFullScreen.value = false;
    final first = Completer<void>();
    var calls = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'fullScreen');
      if (++calls == 1) await first.future;
      if (calls == 3) throw PlatformException(code: 'no window');
      return null;
    });
    final enter = Desktop.fullScreen(true);
    await Desktop.fullScreen(false);
    first.complete();
    await enter;
    expect(Desktop.isFullScreen.value, isFalse);
    await Desktop.fullScreen(true);
    expect(Desktop.isFullScreen.value, isFalse);
    await Desktop.fullScreen(true);
    expect(Desktop.isFullScreen.value, isTrue);
    await Desktop.fullScreen(false);
    expect(Desktop.isFullScreen.value, isFalse);
  }, variant: windows);

  testWidgets('the taskbar badge is only refreshed while unread and reports the latest result', (tester) async {
    final counts = <int>[];
    final delayed = Completer<String>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'badge') return null;
      counts.add((call.arguments as Map)['count'] as int);
      return counts.length == 2 ? delayed.future : '';
    });
    SharedPreferences.setMockInitialValues({});
    final alerts = Alerts(await SharedPreferences.getInstance());
    alerts.groupsLoaded([GroupSummary('g', 'Group', false, mentions: 2)]);
    await tester.pump(const Duration(seconds: 31));
    expect(counts, [2, 2]);
    alerts.clear();
    await tester.pump();
    delayed.complete('An old failure');
    await tester.pump(const Duration(seconds: 65));
    expect(counts, [2, 2, 0]);
    expect(Desktop.badgeProblem, isNull);
  }, variant: windows);

  testWidgets('closing during a foreground check cancels opening the in-game chat', (tester) async {
    final checked = Completer<bool>();
    final commands = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      commands.add(call.method);
      if (call.method == 'foregroundOurs') return checked.future;
      if (call.method == 'gameChat') return 42;
      return null;
    });
    final chat = GameChat.instance;
    final opening = chat.toggle();
    await tester.pump();
    final close = chat.close();
    checked.complete(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await Future.wait([opening, close]);
    expect(commands, ['foregroundOurs']);
    expect(chat.open, isFalse);
  }, variant: windows);

  testWidgets('sign out clears the selected chat and cancels a window Windows is still creating', (tester) async {
    final view = Completer<int>();
    final commands = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'foregroundOurs') return false;
      if (call.method == 'gameChat') {
        final open = (call.arguments as Map)['on'] == true;
        commands.add(open ? 'make' : 'close');
        return open ? view.future : -1;
      }
      commands.add(call.method);
      return null;
    });
    final chat = GameChat.instance;
    chat.place
      ..serverId = 'group'
      ..channelId = 'channel'
      ..servers = true;
    final opening = chat.toggle();
    await tester.pump();
    expect(commands, ['make']);
    final closed = chat.endSession();
    expect(chat.place.channelId, isNull);
    expect(chat.place.serverId, isNull);
    expect(chat.place.servers, isFalse);
    view.complete(24);
    await Future.wait([opening, closed]);
    expect(commands, ['make', 'close']);
    expect(chat.open, isFalse);
    expect(chat.viewId, isNull);
  }, variant: windows);

  testWidgets('a late focus check cannot close the next in-game chat', (tester) async {
    final focus = Completer<bool>();
    var requests = 0;
    var view = 100;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'foregroundOurs') return ++requests == 2 ? focus.future : false;
      if (call.method == 'gameChat') return (call.arguments as Map)['on'] == true ? ++view : -1;
      return null;
    });
    final chat = GameChat.instance;
    Future<void> run(Future<void> command) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      await command;
    }

    windowActive.value = false;
    await run(chat.toggle());
    expect(chat.open, isTrue);
    windowActive.value = true;
    windowActive.value = false;
    await tester.pump(const Duration(milliseconds: 300));
    expect(requests, 2);
    await run(chat.close());
    await run(chat.toggle());
    expect(chat.viewId, 102);
    focus.complete(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(chat.open, isTrue);
    expect(chat.viewId, 102);
    windowActive.value = true;
    await run(chat.close());
    expect(chat.open, isFalse);
  }, variant: windows);
}
