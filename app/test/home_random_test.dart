// Whatever happens in a server and in the app, in any order: the home screen shows what an app opened just then shows.
// Messages, channels, members and the page itself each leave out what they think hasn't changed (the server sends only
// what did, the chat keeps its rows, the page keeps its parts), so together they mustn't leave out something that has.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart' show ChannelChat;
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/dms_view.dart' show openDm;
import 'package:destinova/ui/font_choices.dart' show loadNameFont, nameFontById;
import 'package:destinova/ui/home_screen.dart' show HomeScreen, openChannel;
import 'package:destinova/ui/theme.dart' show Avatar, buildTheme;
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef Json = Map<String, dynamic>;
const _json = {'content-type': 'application/json'};

/// A small server, a big one and two DMs, with people `u0` (you) and on. It answers as Destinova's does: with only what
/// changed since a mark where the app asks for that, and with "still the same" for an answer the app has.
class _Server {
  _Server(int seed) : random = Random(seed), _net = Random(seed + 1) {
    for (final (id, people) in [('team', 9), ('big', 104)]) {
      groups[id] = {
        'id': id,
        'name': id,
        'ownerId': 'u1',
        'isOwner': false,
        'inviteCode': 'CODE',
        'permissions': <String>[],
        'members': [for (var i = 0; i < people; i++) _person(i)],
        'roles': [
          for (final (i, color) in [0xff0000, 0x00ff00].indexed)
            <String, dynamic>{'id': 'role$i', 'name': 'Role $i', 'color': color, 'auto': false, 'permissions': <String>[]},
        ],
        'categories': <Json>[],
        'channels': [for (var i = 0; i < 3; i++) _channel(id, 'channel$i')],
        'rooms': [
          for (var i = 0; i < 2; i++) {'id': '$id-r$i', 'name': 'Room $i', 'position': 5 + i, 'inVoice': <Json>[]},
        ],
        'emojis': <Json>[],
      };
    }
    for (final i in [1, 2]) {
      _channel('dm$i', 'dm');
    }
  }

  final Random random, _net;
  final groups = <String, Json>{};
  final messages = <String, List<Json>>{}; // by channel, as [reads]: how far each person has read
  final reads = <String, Map<String, Json>>{};
  final typing = <String, Set<String>>{};
  final names = <String, Json>{}; // the display names and name fonts people picked, by username
  final blocked = <String>{}; // by you
  final _marks = <String, int>{};
  final _then = <String, Object>{}; // what was answered at each mark
  final _waiting = <void Function()>[];
  int turn = 0;
  Json? mine; // your custom status

  T pick<T>(Iterable<T> from) => from.elementAt(random.nextInt(from.length));

  Json _person(int i) => {
    'id': 'u$i',
    'username': _name(i),
    'status': i % 3 == 0 ? 'online' : 'offline',
    'roleIds': i == 2 ? ['role0'] : <String>[],
  };

  Json _channel(String group, String name) {
    final id = '$group-c${turn++}';
    messages[id] = [];
    reads[id] = {};
    typing[id] = {};
    for (var i = 0; i < 12; i++) {
      write(id, 1 + i % 4, 'message $i with a few words');
    }
    read(id, 0);
    return {'id': id, 'name': name, 'kind': 'text', 'position': turn};
  }

  static String _name(int i) => 'person$i#${1000 + i}';

  /// [said] with the [names] of everyone in it.
  Object? _named(Object? said) => switch (said) {
    Json() => <String, dynamic>{for (final e in said.entries) e.key: _named(e.value), ...?names[said['username']]},
    List() => [for (final one in said) _named(one)],
    _ => said,
  };

  /// Someone's name, or your own words, which are everywhere.
  void changeAll() => [...groups.keys.map((id) => 'group:$id'), ...messages.keys.map((id) => 'channel:$id'), 'calls'].forEach(change);

  Json _read(int who, int seq) => {'userId': 'u$who', 'username': _name(who), 'seq': seq, 'at': 1700000000000 + turn};

  /// [who] has read all of [channel].
  void read(String channel, int who) {
    turn++;
    reads[channel]!['u$who'] = _read(who, messages[channel]!.last['seq'] as int);
  }

  /// You have read [channel] up to [seq]: told to whoever has it open, and to your list of DMs.
  void _youRead(String channel, int seq) {
    if (seq <= (reads[channel]!['u0']!['seq'] as int)) return;
    reads[channel]!['u0'] = _read(0, seq);
    change('channel:$channel');
    if (channel.startsWith('dm')) change('calls');
  }

  /// Something changed: whoever waits for [key] hears it.
  void change(String key) {
    _marks[key] = (_marks[key] ?? 1) + 1;
    for (final wake in [..._waiting]) {
      wake();
    }
  }

  // The run of the server, and how often it changed in that: the app goes by the order of these.
  String _mark(String key) => 'b007.${_marks[key] ?? 1}';

  Json write(String channel, int who, String text, {String? sendTag}) {
    final seq = ++turn;
    final message = {
      'id': 'm$seq',
      'seq': seq,
      'userId': 'u$who',
      'username': _name(who),
      'text': text,
      'at': 1700000000000 + seq * 1000,
      'reactions': <Json>[],
      'sendTag': ?sendTag,
    };
    messages[channel]!.add(message);
    change('channel:$channel');
    change(channel.startsWith('dm') ? 'calls' : 'group:${channel.split('-').first}');
    return message;
  }

  Json? find(String id) => [for (final all in messages.values) ...all].where((m) => m['id'] == id).firstOrNull;
  String channelOf(Json message) => messages.entries.firstWhere((e) => e.value.contains(message)).key;

  void react(Json message, int who, String emoji) {
    final reactions = (message['reactions'] as List).cast<Json>();
    final name = _name(who), one = reactions.where((r) => r['emoji'] == emoji).firstOrNull;
    if (one == null) {
      reactions.add({'emoji': emoji, 'users': [name]});
    } else if (!(one['users'] as List).remove(name)) {
      (one['users'] as List).add(name);
    } else if ((one['users'] as List).isEmpty) {
      reactions.remove(one);
    }
    change('channel:${channelOf(message)}');
  }

  void edit(Json message, String text) {
    message
      ..['text'] = text
      ..['editedAt'] = 1700000000000 + ++turn;
    change('channel:${channelOf(message)}');
  }

  void remove(Json message) {
    message
      ..['deleted'] = true
      ..['text'] = ''
      ..['reactions'] = <Json>[];
    change('channel:${channelOf(message)}');
  }

  int _unread(String channel) {
    final read = reads[channel]!['u0']!['seq'] as int;
    bool counts(Json m) => (m['seq'] as int) > read && m['userId'] != 'u0' && m['deleted'] != true;
    return messages[channel]!.where(counts).length;
  }

  Json _shown(Json m) => {
    ...m,
    'mine': m['userId'] == 'u0',
    'reactions': [
      for (final r in (m['reactions'] as List).cast<Json>()) {...r, 'mine': (r['users'] as List).contains(_name(0))},
    ],
  };

  Json _group(Json group, {required bool dots}) => {
    ...group,
    'channels': [
      for (final c in (group['channels'] as List).cast<Json>())
        {...c, 'unread': min(_unread(c['id'] as String), dots ? 1 : 100), 'canSend': true},
    ],
  };

  Object? _answer(String method, Uri url, Json body, {required bool quiet}) {
    final path = url.pathSegments.skip(1).toList();
    switch ((method, path)) {
      case ('GET', ['me']):
        return {'user': {..._person(0), 'customStatus': ?mine}};
      case ('GET', ['me', 'keys']) || ('GET', ['me', 'chat-keys']):
        return {'chats': <Json>[]};
      case ('GET', ['blocks']):
        return {'blocked': [for (final id in blocked) _person(int.parse(id.substring(1)))]};
      case ('POST', ['blocks', final id]):
        blocked.add(id);
        return <String, Object>{};
      case ('DELETE', ['blocks', final id]):
        blocked.remove(id);
        return <String, Object>{};
      case ('PUT', ['me', 'custom-status']):
        mine = {'text': body['text']};
        for (final g in groups.values) {
          _of(g, 'members').first['customStatus'] = mine;
        }
        changeAll();
        return {'customStatus': mine};
      case ('GET', ['restricts']):
        return {'restricted': <Json>[]};
      case ('GET', ['friends']):
        return {'friends': [_person(1), _person(2)]};
      case ('GET', ['calls']):
        return {'calls': <Json>[], 'mark': _mark('calls'), 'pings': '1', 'friends': '1'};
      case ('GET', ['dms']):
        return {
          'dms': [
            for (final (i, id) in [(1, _dms[0]), (2, _dms[1])])
              {
                'id': 'chat$i',
                'kind': 'dm',
                'title': 'person$i',
                'ownerId': 'u$i',
                'members': [_person(0), _person(i)],
                'channelId': id,
                'unread': _unread(id),
                'last': _shown(messages[id]!.last),
              },
          ],
        };
      case ('GET', ['groups']):
        return {
          'groups': [
            for (final g in groups.values)
              {
                'id': g['id'],
                'name': g['name'],
                'isOwner': false,
                'unread': (g['channels'] as List).any((c) => _unread((c as Json)['id'] as String) > 0),
              },
          ],
        };
      case ('GET', ['groups', final id]):
        final key = 'group:$id', group = _named(_group(groups[id]!, dots: url.queryParameters['dots'] == '1')) as Json;
        final rows = (group['members'] as List).cast<Json>();
        // With the members as they were at the mark it has, only the ones who changed.
        final before = _then['$key ${url.queryParameters['have']}'] as Map<String, String>?;
        final now = _then['$key ${_mark(key)}'] = {for (final m in rows) m['id'] as String: jsonEncode(m)};
        final some = before != null && listEquals([...before.keys], [...now.keys]);
        return {
          'group': {
            for (final e in group.entries)
              if (e.key != 'members' || !some) e.key: e.value else ...{
                'changedMembers': [for (final m in rows) if (before[m['id']] != now[m['id']]) m],
                'memberCount': rows.length,
              },
          },
          'mark': _mark(key),
        };
      case ('GET', ['channels', final id, 'messages']):
        final key = 'channel:$id', dm = id.startsWith('dm'), group = groups[id.split('-').first];
        final here = (group?['channels'] as List?)?.cast<Json>().firstWhere((c) => c['id'] == id);
        final page = {
          'channel': {
            'id': id,
            'kind': dm ? 'dm' : 'server',
            'groupId': dm ? 'chat${id[2]}' : group!['id'],
            'name': dm ? 'person${id[2]}' : here!['name'],
          },
          'messages': [for (final m in messages[id]!) _named(_shown(m))],
          'more': false,
        };
        final receipts = {
          for (final who in reads[id]!.keys.toList()..sort()) if (who != 'u0') who: jsonEncode(reads[id]![who]),
        };
        // With what there was at the mark it has, only who read more since then, and no messages if they're the same.
        final before = _then['$key ${url.queryParameters['since']}'] as (String, Map<String, String>)?;
        final now = _then['$key ${_mark(key)}'] = (jsonEncode(page), receipts);
        final some = before != null && !dm;
        return {
          'retrySafe': true,
          if (before?.$1 == now.$1) 'same': true else ...{'changes': true, ...page},
          'mark': _mark(key),
          'typing': [...typing[id]!],
          'reads': [for (final e in receipts.entries) if (!some || before.$2[e.key] != e.value) jsonDecode(e.value)],
          if (some) 'readsSince': true,
          'members': dm ? 2 : (group!['members'] as List).length,
          'readSeq': reads[id]!['u0']!['seq'],
        };
      case ('POST', ['channels', final id, 'messages']):
        final sent = write(id, 0, body['text'] as String, sendTag: body['sendTag'] as String?);
        _youRead(id, sent['seq'] as int); // writing there is having read it
        return {'message': _shown(sent)};
      case ('POST', ['channels', final id, 'read']):
        // (the app opened to compare with only looks)
        if (!quiet) _youRead(id, body['seq'] as int);
        return <String, Object>{};
      case ('POST', ['messages', final id, 'react']):
        react(find(id)!, 0, body['emoji'] as String);
        return <String, Object>{};
      case ('PATCH', ['messages', final id]):
        edit(find(id)!, body['text'] as String);
        return <String, Object>{};
      case ('DELETE', ['messages', final id]):
        remove(find(id)!);
        return <String, Object>{};
      case ('POST', _):
        return <String, Object>{};
    }
    return null;
  }

  late final _dms = [for (final dm in ['dm1-', 'dm2-']) messages.keys.firstWhere((id) => id.startsWith(dm))];

  int _asked = 0;
  bool gone = false; // nothing is answered anymore

  late final client = MockClient((request) async {
    Future<void> way() => Future<void>.delayed(Duration(milliseconds: _net.nextInt(_slowest)));
    final who = '${request.headers['authorization']} #${++_asked}';
    _log(() => '$who asks ${request.method} ${request.url} ${request.body}');
    await way();
    if (request.url.path == '/api/live') {
      final marks = (jsonDecode(request.url.queryParameters['w']!) as Json).cast<String, String>();
      bool still() => marks.entries.every((e) => _mark(e.key) == e.value);
      if (still()) {
        final heard = Completer<void>();
        void wake() => still() || heard.isCompleted ? null : heard.complete();
        _waiting.add(wake);
        await heard.future.timeout(const Duration(seconds: 25), onTimeout: () {});
        _waiting.remove(wake);
      }
      final now = jsonEncode({'marks': {for (final key in marks.keys) key: _mark(key)}});
      _log(() => '$who hears $now');
      return http.Response(now, 200, headers: _json);
    }
    final body = request.body.isEmpty ? <String, dynamic>{} : jsonDecode(request.body) as Json;
    _log(() => '$who is at the server');
    final said = _answer(request.method, request.url, body, quiet: request.headers['authorization'] == 'Bearer fresh');
    if (said == null) return http.Response('{"error":"Not here"}', 404, headers: _json);
    final text = jsonEncode(_named(said)), tag = '"${text.hashCode}"';
    await way();
    if (gone) await Completer<void>().future;
    _log(() => '$who gets ${request.headers['if-none-match'] == tag ? 'the same: ' : ''}$text');
    return request.headers['if-none-match'] == tag
        ? http.Response('', 304, headers: {'etag': tag})
        : http.Response(text, 200, headers: {..._json, 'etag': tag});
  });
}

/// The app on a screen of its own, signed in as `u0`.
class _App {
  _App(this.state, this.screen);
  final AppState state;
  final Size screen;
  final _page = GlobalKey(), _navigator = GlobalKey<NavigatorState>();

  static Future<_App> open(String token, Size screen) async {
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs, Api('https://home.invalid', token: token))
      ..user = User('u0', 'person0#1000', status: 'online')
      ..groups = [GroupSummary('team', 'team', false), GroupSummary('big', 'big', false)]
      ..showMembers = prefs.getBool('showMembers') ?? true;
    unawaited(state.resumeSession());
    return _App(state, screen);
  }

  void close() {
    state.live.stop();
    state.alerts.clear(); // (the number on the taskbar button)
    state.dispose();
  }

  late final widget = SizedBox.fromSize(
    size: screen,
    child: MediaQuery(
      data: MediaQueryData(size: screen),
      child: RepaintBoundary(
        key: _page,
        child: AppScope(
          state: state,
          child: MaterialApp(
            navigatorKey: _navigator,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLanguage.names.keys,
            theme: buildTheme(),
            home: const HomeScreen(),
          ),
        ),
      ),
    ),
  );

  void go(String? channel) {
    _navigator.currentState!.popUntil((route) => route.isFirst);
    late BuildContext home;
    void find(Element e) => e.widget is HomeScreen ? home = e : e.visitChildren(find);
    _page.currentContext!.visitChildElements(find);
    if (state.dms.where((d) => d.channelId == channel).firstOrNull case final dm?) openDm(home, state, dm);
    if (state.group?.channels.where((c) => c.id == channel).firstOrNull case final c?) openChannel(home, state, c);
  }

  /// Everything on screen: words and icons with their colours, people with their dots, and where each is.
  List<String> get shows {
    final page = _page.currentContext!.findRenderObject()! as RenderBox;
    final all = <String>[];
    void look(Element e) {
      final box = e.renderObject;
      final what = switch (e.widget) {
        RichText(:final text) =>
          '"${text.toPlainText()}" ${text.style?.color} ${text.style?.fontWeight} ${text.style?.fontFamily}',
        Avatar(:final name, :final status) => '$name $status',
        DecoratedBox(decoration: BoxDecoration(:final color?)) => 'a box in $color',
        _ => null,
      };
      if (what != null && box is RenderBox && box.hasSize) {
        final at = box.localToGlobal(Offset.zero, ancestor: page) & box.size;
        final where = [at.left, at.top, at.width, at.height].map((n) => n.round());
        if (at.overlaps(Offset.zero & screen)) all.add('$what at $where');
      }
      e.debugVisitOnstageChildren(look);
    }

    _page.currentContext!.visitChildElements(look);
    return all..sort();
  }
}

// Others, and more of them: --dart-define=SEED=3 --dart-define=SEEDS=16 --dart-define=STEPS=16
const _seed = int.fromEnvironment('SEED', defaultValue: 2), _seeds = int.fromEnvironment('SEEDS', defaultValue: 1);
const _fonts = ['bangers', 'caveat']; // that people pick for their names
const _steps = int.fromEnvironment('STEPS', defaultValue: 10);

// On a slow connection answers overtake each other more, and more happens at once then: --dart-define=NET=400 is how long
// a request, and its answer, can take in milliseconds. [_longer]: what's waited for them on top of what's usual.
const _slowest = int.fromEnvironment('NET', defaultValue: 60), _longer = (_slowest - 60) * 4;

// Everything that happens, is asked and is answered, to see how it went wrong: --dart-define=LOG=true
const _logs = bool.fromEnvironment('LOG');
void _log(String Function() what) {
  if (_logs) debugPrint('${TestWidgetsFlutterBinding.instance.clock.now().toIso8601String().substring(14, 23)} ${what()}');
}

void main() {
  // (No text is laid out again in a test when its font comes in.)
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await Future.wait([for (final font in _fonts) loadNameFont(nameFontById(font)!)]);
  });
  for (var seed = _seed; seed < _seed + _seeds; seed++) {
    for (final (name, screen, platform) in const [
      ('a wide window', Size(1300, 800), TargetPlatform.windows),
      ('a phone', Size(400, 800), TargetPlatform.android),
    ]) {
      testWidgets('$name shows what an app opened just then shows, whatever happened before ($seed)', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        // How long the app goes without asking for all of it goes by the real clock, so by how fast this runs: in some
        // it always asks, in the others never.
        Api.wholeEvery = ChannelChat.wholeEvery = seed % 4 == 0 ? Duration.zero : const Duration(days: 1);
        try {
          await _run(tester, _Server(seed), screen);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }
}

Future<void> _run(WidgetTester tester, _Server server, Size screen) async {
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  // The framework (in a debug build only) says a member's hover shade can't be seen on the list's own colour.
  final report = FlutterError.onError;
  FlutterError.onError = (details) {
    if (!details.toString().contains('ListTile background color or ink splashes')) report?.call(details);
  };
  addTearDown(() => FlutterError.onError = report);
  // (room for the other app next to it)
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(screen.width * 2, screen.height);
  addTearDown(tester.view.reset);
  addTearDown(() => windowShown.value = true);
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({'alerts.notifications': false, 'lastGroup': 'team', 'lastView': 'server'});
  await http.runWithClient(() async {
    Future<void> wait(int ms) async {
      for (; ms > 0; ms -= 100) {
        await tester.pump(Duration(milliseconds: min(ms, 100)));
      }
    }

    final app = await _App.open('test', screen), state = app.state, random = server.random;
    Future<void> show([_App? other]) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(left: 0, top: 0, child: app.widget),
            if (other != null) Positioned(left: screen.width, top: 0, child: other.widget),
          ],
        ),
      ),
    );
    await show();
    await wait(1500 + _longer);
    final theirs = _theirs(server, state), yours = {...theirs, ..._yours(server, app)}, story = <String>[];
    Future<void> events() async {
      for (var n = server.pick(_longer == 0 ? [1, 1, 2, 4] : [3, 5, 8]); n > 0; n--) {
        // Nobody taps in a window they don't see, nor leaves a chat before its messages are there.
        final events = windowShown.value && (state.chat?.loaded ?? true) ? yours : theirs;
        final event = server.pick(events.keys);
        story.add(event);
        _log(() => 'EVENT $event');
        events[event]!();
        await wait(random.nextInt(4) * 50);
      }
      if (!windowShown.value) {
        await wait(server.pick([300, 3000, 40000]));
        windowShown.value = true;
      }
      await wait(2000 + _longer);
      // On a phone the open chat shows new names and colours with the next thing said in it.
      if (screen.width < 820 && state.chat != null) server.write(state.chat!.channelId, 3, 'and then ${server.turn}');
      // The lists of servers and DMs are otherwise only asked for every 15 and 8 seconds.
      unawaited(state.refreshGroups(poll: true));
      unawaited(state.loadDms(poll: true));
      await wait(500 + _longer);
    }

    /// An app opened now next to it, at the same place.
    Future<void> compare(_App other) async {
      await show(other);
      await wait(1500 + _longer);
      final open = state.chat?.channelId;
      if (!state.showFriends && other.state.showFriends) await other.state.openGroup(state.group!.id);
      if (other.state.chat?.channelId != open) other.go(open);
      state.chat?.clearUnread();
      other.state.chat?.clearUnread();
      await wait(1000 + _longer);
      final here = app.shows, there = other.shows, onlyHere = [...here], onlyThere = [...there];
      there.forEach(onlyHere.remove);
      here.forEach(onlyThere.remove);
      _log(() => 'compared: ${onlyHere.isEmpty && onlyThere.isEmpty ? 'the same' : 'not the same'}');
      expect([onlyHere, onlyThere], [isEmpty, isEmpty], reason: 'after ${story.join(', ')}');
    }

    try {
      for (var step = 0; step < _steps; step++) {
        await events();
        final other = await _App.open('fresh', screen);
        try {
          await compare(other);
        } finally {
          await show();
          other.close();
        }
      }
    } finally {
      server.gone = true;
      await tester.pumpWidget(const SizedBox());
      app.close();
      await tester.pump(const Duration(minutes: 1));
    }
  }, () => server.client);
}

List<Json> _of(Json group, String what) => (group[what] as List).cast<Json>();

/// What others do, mostly where [state] is.
Map<String, void Function()> _theirs(_Server server, AppState state) {
  final random = server.random;
  Json group() => server.groups[random.nextInt(4) == 0 ? 'team' : state.group?.id ?? 'big']!;
  String channel() =>
      random.nextInt(4) > 0 && state.chat != null ? state.chat!.channelId : server.pick(server.messages.keys);
  int someone() => 1 + random.nextInt(8);
  void message(void Function(Json) change) {
    final some = server.messages[channel()]!.reversed.take(4).where((m) => m['deleted'] != true);
    if (some.isNotEmpty) change(server.pick(some));
  }

  void change(void Function(Json) edit) {
    final g = group();
    edit(g);
    server.change('group:${g['id']}');
  }

  void member(void Function(Json) edit) => change((g) => edit(server.pick(_of(g, 'members').skip(1).take(8))));
  return {
    'write': () => server.write(channel(), someone(), 'words ${server.turn}'),
    'write more': () {
      final to = channel();
      for (var i = 0; i < 3; i++) {
        server.write(to, someone(), 'more ${server.turn} @person0');
      }
    },
    'edit': () => message((m) => m['userId'] == 'u0' ? null : server.edit(m, 'edited ${server.turn}')),
    'delete': () => message(server.remove),
    'react': () => message((m) => server.react(m, someone(), server.pick(['👍', '❤️']))),
    'type': () {
      final to = channel(), who = 'person${someone()}';
      if (!server.typing[to]!.remove(who)) server.typing[to]!.add(who);
      server.change('channel:$to');
    },
    'read': () {
      final to = channel();
      for (var n = server.pick([1, 3]); n > 0; n--) {
        server.read(to, someone());
      }
      server.change('channel:$to');
    },
    'status': () => member((m) => m['status'] = server.pick(['online', 'idle', 'dnd', 'offline'])),
    'custom status': () => member((m) => m['customStatus'] = {'text': 'busy ${server.turn}'}),
    // (over an hour from now, or an hour ago)
    'words with an end': () => member((m) => m['customStatus'] = {
      'text': 'busy for now ${server.turn}',
      'until': DateTime.now().add(Duration(hours: server.pick([1, -1]))).millisecondsSinceEpoch,
    }),
    'game': () => member((m) => m['activity'] = server.pick([
      null,
      {'kind': 'playing', 'name': 'Game ${server.turn}', 'since': 1700000000000},
      {'kind': 'using', 'name': 'App ${server.turn}', 'since': 1700000000000, 'icon': 'icon${server.turn}'},
    ])),
    'streaming': () => member((m) => m['streaming'] = server.pick([null, {'since': 1700000000000}])),
    'live': () => member((m) => m['live'] = [
      if (random.nextBool()) {'on': 'twitch', 'url': 'https://www.twitch.tv/a', 'channel': 'a'},
    ]),
    'music': () => member((m) => m['listening'] = server.pick([
      null,
      {'on': 'spotify', 'kind': 'track', 'title': 'Song ${server.turn}', 'artist': 'Band'},
    ])),
    'name': () {
      final font = server.pick([null, ..._fonts]);
      server.names[_Server._name(someone())] = {'displayName': 'Name ${++server.turn}', 'nameFont': ?font};
      server.changeAll();
    },
    'nickname': () => member((m) => m['nickname'] = 'Nick ${++server.turn}'),
    'roles': () => member((m) => m['roleIds'] = [for (final r in ['role0', 'role1']) if (random.nextBool()) r]),
    'role colour': () => change((g) => server.pick(_of(g, 'roles'))['color'] = 0x100000 + random.nextInt(0xefffff)),
    'role icon': () => change((g) => server.pick(_of(g, 'roles'))['icon'] = server.pick([null, '🎮', '🎲'])),
    'owner': () => change((g) => g['ownerId'] = 'u${someone()}'),
    'channel name': () => change((g) {
      final c = server.pick(_of(g, 'channels'))..['name'] = 'name${++server.turn}';
      server.change('channel:${c['id']}');
    }),
    'new channel': () => change((g) {
      if (_of(g, 'channels').length < 6) {
        (g['channels'] as List).add(server._channel(g['id'] as String, 'new${server.turn}'));
      }
    }),
    'server name': () => change((g) => g['name'] = '${g['id']} ${++server.turn}'),
    'leaves': () => change((g) => _of(g, 'members').length > 9 ? (g['members'] as List).removeLast() : null),
    'joins': () => change((g) => (g['members'] as List).add(server._person(200 + ++server.turn))),
    'voice': () => change((g) {
      final who = server._person(someone()), rooms = _of(g, 'rooms');
      for (final r in rooms) {
        (r['inVoice'] as List).removeWhere((m) => (m as Json)['id'] == who['id']);
      }
      if (random.nextInt(3) > 0) (server.pick(rooms)['inVoice'] as List).add(who);
    }),
  };
}

/// What you do in [app].
Map<String, void Function()> _yours(_Server server, _App app) {
  final state = app.state;
  void later(Future<void> done) => unawaited(done.catchError((Object _) {}));
  void send(List<String> words) {
    if (state.chat case final chat? when chat.isServer) [for (final w in words) chat.send(w)].forEach(later);
  }

  void own(Future<void> Function(ChannelChat, ChatMessage) act) {
    final mine = state.chat?.messages.reversed.where((m) => m.mine && m.seq > 0).firstOrNull;
    if (mine != null) later(act(state.chat!, mine));
  }

  return {
    'open channel': () {
      if (!state.showFriends && state.group != null) app.go(server.pick(state.group!.channels).id);
    },
    'open server': () {
      app.go(null);
      later(state.openGroup(server.pick(['team', 'big'])));
    },
    'open DM': () {
      if (state.dms.isNotEmpty) app.go(server.pick(state.dms).channelId);
    },
    'home': () {
      app.go(null);
      state.openFriends();
    },
    'send': () => send(['mine ${server.turn}']),
    'send twice': () => send(['one ${server.turn}', 'two ${server.turn}']),
    'react here': () {
      final shown = state.chat?.messages.reversed.take(5).where((m) => m.seq > 0) ?? const <ChatMessage>[];
      if (shown.isNotEmpty) later(state.chat!.react(server.pick(shown), server.pick(['👍', '🎉'])));
    },
    'edit mine': () => own((chat, m) async {
      if (chat.isServer) await chat.edit(m, 'mine, edited ${server.turn}');
    }),
    'delete mine': () => own((chat, m) => chat.delete(m, forEveryone: true)),
    'your words': () => later(state.setCustomStatus(text: server.pick(['', 'mine ${server.turn}']))),
    'block': () {
      final who = 'u${1 + server.random.nextInt(8)}';
      later(state.setBlocked(who, !state.isBlocked(who)));
    },
    'members': () {
      if (app.screen.width > 820) later(state.toggleMembers());
    },
    'reload': () => later(state.reloadGroup(quiet: true)),
    'look away': () => windowShown.value = false,
  };
}
