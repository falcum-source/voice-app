import 'dart:async';
import 'dart:convert';

import 'package:destinova/activity.dart';
import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _game = {'path': r'D:\Games\ZZZ\ZenlessZoneZero.exe'};
const _editor = {'path': r'C:\editor.exe'};
const _scan = Duration(seconds: 15);

class _Api extends Api {
  _Api() : super('https://test.invalid', token: 'first');

  final reports = <(String?, Activity?)>[];
  final songs = <String?>[];
  final calls = <String?>[];
  bool loseReply = false;
  Future<Activity?> Function(Activity?)? answer;

  @override
  Future<void> ping() async {}

  @override
  Future<void> setListening(String? window) async => songs.add(window);

  @override
  Future<void> setStreaming({String? roomId, String? callId}) async {
    calls.add(callId ?? roomId);
    if (loseReply) throw ApiException.unreachable();
  }

  @override
  Future<Activity?> setActivity(Activity? activity) async {
    reports.add((token, activity));
    return answer == null ? activity : await answer!(activity);
  }
}

class _Voice extends VoiceController {
  bool live = false;
  @override
  bool get connected => live;
  @override
  bool get sharingScreen => live;
}

class _State extends AppState {
  _State(super.prefs, super.api);

  final _voice = _Voice();
  @override
  _Voice get voice => _voice;
}

class _Desktop {
  final api = _Api();
  late final _State state;
  List<Map<String, String>> windows = [_game];
  Completer<void>? scan;
  Completer<String>? music;
  int scans = 0;

  Future<void> setup(WidgetTester tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'getSources') return <String, Object>{'sources': <Object>[]};
        if (call.method == 'runningApps') {
          scans++;
          final open = windows;
          await scan?.future;
          return open;
        }
        if (call.method == 'spotifyTitle') return music?.future;
        return null;
      });
    }
    SharedPreferences.setMockInitialValues({});
    state = _State(await SharedPreferences.getInstance(), api)..user = User('me', 'player');
  }
}

void main() {
  testWidgets('a desktop launch identifies its own reports and other requests even with a restored sign-in', (_) async {
    final requests = <http.Request>[];
    Api launch() => Api('https://test.invalid', token: 'same-login', device: 'same-install');
    await http.runWithClient(
      () async {
        final api = launch();
        final accepted = await api.setActivity(Activity('Celeste', DateTime.fromMillisecondsSinceEpoch(456)));
        expect(accepted?.since.millisecondsSinceEpoch, 123);
        await api.setStatus('online');
        await launch().setActivity(null);
      },
      () => MockClient((req) async {
        requests.add(req);
        return http.Response('{"activity":{"name":"Celeste","since":123}}', 200);
      }),
    );
    final runs = [for (final req in requests) req.headers['x-activity-run']];
    expect(runs, everyElement(isNotNull));
    expect(runs[0], runs[1]);
    expect(runs[2], isNot(runs[0]));
    expect(jsonDecode(requests.first.body), {'name': 'Celeste', 'kind': 'playing', 'since': 456});
    expect(jsonDecode(requests.last.body), {'name': null});
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  void desktopTest(String name, Future<void> Function(WidgetTester, _Desktop) body) {
    testWidgets(name, (tester) async {
      final pc = _Desktop();
      await pc.setup(tester);
      try {
        await tester.pump(const Duration(seconds: 1)); // initial audio device check
        await body(tester, pc);
      } finally {
        pc.state.dispose();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  desktopTest('a screen share reports once and a lost reply is cleared after reconnecting', (tester, pc) async {
    pc.windows = [];
    pc.state.activityWatch.start();
    await tester.pump();
    pc.api.loseReply = true;
    pc.state.voice
      ..dmCall = true
      ..roomId = 'chat'
      ..live = true;
    pc.state.notifyListeners();
    await tester.pump();
    expect(pc.api.calls, ['chat']);
    expect(pc.state.myStreaming?.callId, 'chat');
    await pc.state.setShareStreaming(false);
    expect(pc.state.myStreaming, isNull);
    pc.api.loseReply = false;
    pc.state.serverUpdate.started();
    await tester.pump(const Duration(seconds: 3));
    expect(pc.api.calls, ['chat', null]);
    pc.state.voice.live = false;
  });

  desktopTest('startup reconciles empty activity once, and quitting without a call ends a game', (tester, pc) async {
    pc.windows = [];
    pc.state.activityWatch.start();
    await tester.pump();
    await tester.pump(_scan);
    expect(pc.api.reports, [('first', null)]);
    pc.windows = [_game];
    await tester.pump(_scan);
    expect(pc.api.reports.last.$2?.name, 'Zenless Zone Zero');
    await pc.state.prepareForExit();
    expect(pc.api.reports.last, ('first', null));
    expect(pc.state.myActivity, isNull);
  });

  desktopTest('a pending poll cannot reopen a finished game while the app exits', (tester, pc) async {
    pc.state.activityWatch.start();
    await tester.pump(const Duration(seconds: 14));
    await pc.state.prepareForExit();
    await tester.pump(const Duration(seconds: 4)); // a call may still be leaving
    expect(pc.api.reports.last.$2, isNull);
    expect(pc.state.myActivity, isNull);
    await tester.pump(_scan); // the installer failed and the app stayed open
    expect(pc.api.reports.last.$2?.name, 'Zenless Zone Zero');
  });

  desktopTest('a server update restores current activity as soon as the server is available', (tester, pc) async {
    pc.music = Completer<String>()..complete('Band - Track');
    pc.state.activityWatch.start();
    await tester.pump();
    final first = pc.api.reports.single.$2!;
    pc.state.serverUpdate.started();
    await tester.pump(const Duration(seconds: 3));
    expect(pc.state.serverUpdate.showing, isFalse);
    expect(pc.api.reports, hasLength(2));
    expect(pc.api.reports.last.$2?.since, first.since);
    expect(pc.api.songs, ['Band - Track', 'Band - Track']);
    await pc.state.prepareForExit();
    expect(pc.api.reports.last.$2, isNull);
    expect(pc.api.songs.last, isNull);
  });

  desktopTest('lost replies are reconciled even when the game closes before the next scan', (tester, pc) async {
    pc.api.answer = (a) async {
      if (a != null) throw ApiException.unreachable();
      return null;
    };
    pc.state.activityWatch.start();
    await tester.pump();
    pc.windows = [];
    await tester.pump(_scan);
    await tester.pump(_scan);
    expect(pc.api.reports.last.$2, isNull);
    expect(pc.state.myActivity, isNull);
  });

  desktopTest('a slow reply cannot keep quit waiting indefinitely', (tester, pc) async {
    final stalled = Completer<Activity?>();
    pc.api.answer = (a) => stalled.future;
    pc.state.activityWatch.start();
    await tester.pump();
    var exited = false;
    final closing = pc.state.prepareForExit().then((_) => exited = true);
    await tester.pump(const Duration(milliseconds: 650));
    expect(pc.api.reports.last.$2, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(exited, isTrue);
    await closing;
    stalled.complete(null);
    await tester.pump();
  });

  desktopTest('removing a manual activity ends it immediately even when the program stays open', (tester, pc) async {
    pc.windows = [_editor];
    pc.state.activityApps = const [ActivityApp(r'C:\editor.exe', 'Writing')];
    pc.state.activityWatch.start();
    await tester.pump();
    expect(pc.api.reports.last.$2?.name, 'Writing');
    await pc.state.setActivityApps([]);
    await tester.pump();
    expect(pc.api.reports.last.$2, isNull);
    expect(pc.state.myActivity, isNull);
  });

  desktopTest('a relaunch honours the earlier live timer and checks in while the game stays open', (tester, pc) async {
    var now = DateTime.utc(2026, 12, 20, 12);
    final since = now.subtract(const Duration(minutes: 20));
    final watch = ActivityWatch(pc.state, now: () => now);
    pc.api.answer = (a) async => a == null ? null : Activity(a.name, since);
    try {
      watch.start();
      await tester.pump();
      expect(pc.state.myActivity?.since, since);
      now = now.subtract(const Duration(milliseconds: 150)); // slight jitter between responses and timer ticks
      for (var i = 0; i < 3; i++) {
        now = now.add(_scan);
        await tester.pump(_scan);
      }
      expect(pc.api.reports, hasLength(2));
      expect(pc.api.reports.last.$2?.since, since);
      // One missed scan is tolerated, a second ends the interval.
      pc.windows = [];
      await tester.pump(_scan);
      expect(pc.state.myActivity?.name, 'Zenless Zone Zero');
      await tester.pump(_scan);
      expect(pc.api.reports.last.$2, isNull);
    } finally {
      watch.dispose();
    }
  });

  desktopTest('a scan that finishes after sharing is disabled cannot publish its result', (tester, pc) async {
    pc.scan = Completer<void>();
    pc.state.activityWatch.start();
    await tester.pump();
    await pc.state.setShareActivity(false);
    pc.scan!.complete();
    await tester.pump();
    expect(pc.api.reports, [('first', null)]);
    expect(pc.state.myActivity, isNull);
    await tester.pump(_scan);
    expect(pc.scans, 1);
    await pc.state.setShareActivity(true);
    await tester.pump();
    expect(pc.state.myActivity?.name, 'Zenless Zone Zero');
  });

  desktopTest('turning sharing off during an upload clears it as soon as the upload settles', (tester, pc) async {
    final pending = Completer<Activity?>();
    pc.api.answer = (a) => pending.future;
    pc.state.activityWatch.start();
    await tester.pump();
    expect(pc.api.reports.single.$2, isNotNull);
    await pc.state.setShareActivity(false);
    expect(pc.state.myActivity, isNull);
    pending.complete(pc.api.reports.single.$2);
    await tester.pump();
    expect(pc.api.reports.last.$2, isNull);
    expect(pc.state.myActivity, isNull);
  });

  desktopTest('switching accounts during a scan discards the old result and reconciles the new account', (
    tester,
    pc,
  ) async {
    pc.scan = Completer<void>();
    pc.state.activityWatch.start();
    await tester.pump();
    pc.windows = [];
    pc.api.token = 'second';
    pc.state.user = User('next', 'other');
    pc.state.notifyListeners();
    pc.scan!.complete();
    await tester.pump();
    expect(pc.api.reports, [('second', null)]);
    expect(pc.state.myActivity, isNull);
  });

  desktopTest('games win name collisions and changing to an added app updates the kind', (tester, pc) async {
    pc.music = Completer<String>(); // a stalled music read must not hold up the game
    pc.windows = [_game, _editor];
    pc.state.activityApps = const [ActivityApp(r'C:\editor.exe', 'Zenless Zone Zero')];
    pc.state.activityWatch.start();
    await tester.pump();
    expect(pc.state.myActivity?.kind, 'playing');
    pc.windows = [_editor];
    await tester.pump(_scan);
    expect(pc.state.myActivity?.kind, 'using');
    expect(pc.api.reports.last.$2?.kind, 'using');
    pc.music!.complete('');
    await tester.pump();
  });

  desktopTest('long game names fit the server limit and a rejected replacement clears the old game', (
    tester,
    pc,
  ) async {
    final folder = '🎮' * 70;
    pc.windows = [
      {'path': 'D:\\Steam\\steamapps\\common\\$folder\\play.exe'},
    ];
    pc.state.activityWatch.start();
    await tester.pump();
    expect(pc.api.reports.single.$2?.name, '🎮' * 64);
    pc.api.answer = (a) async {
      if (a != null) throw ApiException(400, 'Invalid name');
      return null;
    };
    pc.windows = [_game];
    await tester.pump(_scan);
    expect(pc.api.reports.last.$2, isNull);
    expect(pc.state.myActivity, isNull);
    final attempts = pc.api.reports.length;
    await tester.pump(_scan);
    expect(pc.api.reports, hasLength(attempts));
  });
}
