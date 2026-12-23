import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:destinova/activity.dart';
import 'package:destinova/desktop.dart';
import 'package:destinova/quiet_update.dart';
import 'package:destinova/updater.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Moment = ({Duration idle, bool fullScreen, bool? metered});

class _Call extends ChangeNotifier {
  bool on = false;
  void set(bool value) {
    on = value;
    notifyListeners();
  }
}

/// A computer nobody is at, with an update out. [log] is all it asked for and fetched.
class _Computer {
  _Computer._(this.prefs);
  final SharedPreferences prefs;
  final call = _Call();
  final log = <String>[];
  var time = DateTime(2026, 12, 23);
  bool quiet = true, online = true, saved = false;
  AvailableUpdate? offered = _build('a');
  Future<void> stop = Completer<void>().future;
  Completer<String?>? slow; // the download, when it doesn't come in at once
  late QuietUpdate app;

  static AvailableUpdate _build(String name) =>
      AvailableUpdate(name, Uri.parse('https://example.com/$name'), name.padRight(64, '0'));

  static Future<_Computer> on([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    return _Computer._(await SharedPreferences.getInstance())..restart();
  }

  void restart() => app = QuietUpdate(
    prefs,
    changes: call,
    busy: () => call.on,
    quiet: () async => quiet && !call.on,
    find: () async {
      log.add('ask');
      if (!online) throw Exception('Offline');
      return offered;
    },
    download: (update, stop) async {
      log.add('fetch ${update.version}');
      this.stop = stop;
      if (slow case final slow?) {
        return Future.any([slow.future, stop.then((_) => throw Exception('Stopped'))]);
      }
      saved = true;
      return '/installer';
    },
    saved: () async => saved,
    now: () => time,
  );

  Future<void> after(Duration wait) {
    time = time.add(wait);
    return app.look();
  }

  /// What was asked and fetched since the last time.
  List<String> take() {
    final taken = log.toList();
    log.clear();
    return taken;
  }
}

const _tick = Duration(minutes: 10);

void main() {
  setUp(TestWidgetsFlutterBinding.ensureInitialized);

  test('an update is fetched once while nobody is here, and nothing is read again for it', () async {
    final pc = await _Computer.on();
    await pc.app.look();
    expect(pc.take(), ['ask', 'fetch a']);
    for (var i = 0; i < 40; i++) {
      await pc.after(_tick); // 6 hours and 40 minutes
    }
    expect(pc.take(), ['ask'], reason: 'asked again after 6 hours, but the build is here');
    // Closed and opened again: still.
    pc.restart();
    await pc.after(_tick);
    expect(pc.take(), isEmpty);
    // Deleted since (no longer offered for a while, or Windows tidied up its temp folder): once a day at most.
    pc.saved = false;
    await pc.after(const Duration(hours: 6));
    expect(pc.take(), ['ask']);
    await pc.after(const Duration(hours: 12));
    expect(pc.take(), ['ask', 'fetch a']);
  });

  test('a build that never gets here whole is not fetched over and over', () async {
    Future<int> inAWeek({Object? error}) async {
      final pc = await _Computer.on();
      if (error != null) pc.slow = Completer()..future.ignore();
      if (error != null) pc.slow!.completeError(error);
      for (var i = 0; i < 7 * 24 * 6; i++) {
        pc.saved = false; // a virus scanner takes it away each time
        await pc.after(_tick);
      }
      return pc.take().where((what) => what == 'fetch a').length;
    }

    expect(await inAWeek(), 7);
    expect(await inAWeek(error: const FileSystemException('The downloaded update was damaged')), 7);
  });

  test('nothing happens in a call, while someone is here, or for a build there is none of', () async {
    final pc = await _Computer.on();
    pc.call.on = true;
    await pc.app.look();
    pc.call.on = false;
    pc.quiet = false;
    await pc.after(_tick);
    expect(pc.take(), isEmpty);
    pc.quiet = true;
    pc.offered = null;
    await pc.after(_tick);
    expect(pc.take(), ['ask']);
    await pc.after(const Duration(hours: 5));
    expect(pc.take(), isEmpty);
  });

  test('several builds a day: one is fetched', () async {
    final pc = await _Computer.on();
    await pc.app.look();
    pc.offered = _Computer._build('b');
    for (var i = 0; i < 3; i++) {
      await pc.after(const Duration(hours: 6));
    }
    expect(pc.take(), ['ask', 'fetch a', 'ask', 'ask', 'ask']);
    await pc.after(const Duration(hours: 6));
    expect(pc.take(), ['ask', 'fetch b']);
  });

  test('a call stops it at once, and it goes on the next quiet time', () async {
    final pc = await _Computer.on();
    final slow = pc.slow = Completer();
    var stopped = false;
    final looking = pc.app.look();
    await pumpEventQueue();
    unawaited(pc.stop.then((_) => stopped = true));
    pc.call.set(false);
    await pumpEventQueue();
    expect(stopped, isFalse);
    await pc.app.look();
    expect(pc.take(), ['ask', 'fetch a'], reason: 'one at a time');
    pc.call.set(true);
    await looking;
    await pumpEventQueue();
    expect(stopped, isTrue);
    pc.call.set(false);
    // Without asking again. This time it comes in.
    final next = pc.after(_tick);
    await pumpEventQueue();
    slow.complete('/installer');
    pc.saved = true;
    await next;
    expect(pc.take(), ['fetch a']);
    await pc.after(_tick);
    expect(pc.take(), isEmpty);
  });

  testWidgets('someone back at the computer stops it within seconds', (tester) async {
    final pc = await _Computer.on();
    pc.slow = Completer();
    var ended = false;
    unawaited(pc.app.look().then((_) => ended = true));
    await tester.pump(const Duration(seconds: 20));
    expect(ended, isFalse);
    pc.quiet = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(ended, isTrue);
  });

  test('a connection that breaks each time is left alone after a few tries', () async {
    final pc = await _Computer.on();
    pc.slow = Completer()..future.ignore();
    pc.slow!.completeError(Exception('Broken'));
    for (var i = 0; i < 30; i++) {
      await pc.after(_tick);
    }
    expect(pc.take(), ['ask', 'fetch a', 'fetch a', 'fetch a', 'fetch a']);
    // No connection to ask over: the same.
    pc.online = false;
    for (var i = 0; i < 40; i++) {
      await pc.after(_tick);
    }
    expect(pc.take(), ['ask']);
  });

  testWidgets('nobody here: 5 minutes without a touch, nothing full screen, and no metered connection', (tester) async {
    Future<bool?> here(List<_Moment?> moments) async {
      var i = 0;
      bool? answer;
      unawaited(nobodyHere(() async => moments[i < moments.length - 1 ? i++ : i]).then((a) => answer = a));
      await tester.pump();
      for (var s = 0; s < 6 && answer == null; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
      return answer;
    }

    _Moment moment({int minutes = 5, bool fullScreen = false, bool? metered = false}) =>
        (idle: Duration(minutes: minutes), fullScreen: fullScreen, metered: metered);
    expect(await here([moment()]), isTrue);
    expect(await here([moment(minutes: 4)]), isFalse);
    expect(await here([moment(fullScreen: true)]), isFalse);
    expect(await here([moment(metered: true)]), isFalse);
    expect(await here([null]), isFalse);
    // Windows takes a moment to say what the connection is.
    expect(await here([moment(metered: null), moment()]), isTrue);
    expect(await here([moment(metered: null), moment(metered: true)]), isFalse);
    expect(await here([moment(metered: null), moment(minutes: 0)]), isFalse);
    expect(await here([moment(metered: null)]), isFalse);
  });

  testWidgets('a game played with a controller counts as being here', (tester) async {
    Map<String, Object> app(String path, {bool game = false}) =>
        {'path': path, 'title': '', 'foreground': false, 'fullscreen': false, 'name': '', 'game': game};
    var apps = [app(r'C:\Program Files\Google\Chrome\chrome.exe', game: true), app(r'C:\Windows\explorer.exe')];
    const channel = MethodChannel('destinova/desktop');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'runningApps');
      return apps;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    expect(await gameRunning(), isFalse);
    apps = [...apps, app(r'D:\SteamLibrary\steamapps\common\Hollow Knight\hollow_knight.exe')];
    expect(await gameRunning(), isTrue);
    apps = [app(r'D:\Games\Something.exe', game: true)];
    expect(await gameRunning(), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the runner says whether anyone is here', (tester) async {
    Object? answer = {'idle': 400, 'fullScreen': false, 'metered': -1};
    const channel = MethodChannel('destinova/desktop');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'quietMoment');
      return answer;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    expect(await Desktop.quietMoment(), (idle: const Duration(seconds: 400), fullScreen: false, metered: null));
    answer = {'idle': 0, 'fullScreen': true, 'metered': 1};
    expect(await Desktop.quietMoment(), (idle: Duration.zero, fullScreen: true, metered: true));
    answer = {'idle': 0, 'fullScreen': true, 'metered': 0};
    expect((await Desktop.quietMoment())?.metered, isFalse);
    answer = null;
    expect(await Desktop.quietMoment(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
