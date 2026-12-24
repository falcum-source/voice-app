// Opening the app and signing in, against a small server that answers when the test lets it: what shows when, and
// that nothing of one sign-in reaches the next.
import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:destinova/api.dart';
import 'package:destinova/audio_mode.dart';
import 'package:destinova/chat.dart' show ChatCache;
import 'package:destinova/device_heat.dart';
import 'package:destinova/e2ee.dart';
import 'package:destinova/memory_trim.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/window_active.dart' show windowActive;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _password = 'a test pass phrase';

/// Someone with an account: their key pair (as the server and their device keep it), one DM and one server.
class _Account {
  _Account._(this.id, this.stored, this.saved, this.chatKey, this.wrapped, this.preview);
  final String id;
  final Map<String, dynamic> stored; // GET /api/me/keys
  final String saved; // kept on the device
  final List<int> chatKey;
  final Map<String, dynamic> wrapped; // GET /api/me/chat-keys
  final String preview; // the DM's last message, scrambled

  String get token => 'token-$id';
  Map<String, dynamic> get user => {'id': id, 'username': '$id#0001'};
  Map<String, dynamic> get dm => {
    'id': 'dm-$id',
    'channelId': 'dm-channel-$id',
    'title': 'Sam',
    'ownerId': 'sam',
    'unread': 1,
    'members': <Object>[],
    'last': {'text': '', 'cipher': preview, 'enc': 1, 'at': 5},
  };

  static Future<_Account> make(String id) async {
    final x25519 = X25519(), aes = AesGcm.with256bits();
    final seed = SecretKeyData.random(length: 32).bytes, salt = SecretKeyData.random(length: 16).bytes;
    final public = (await (await x25519.newKeyPairFromSeed(seed)).extractPublicKey()).bytes;
    final lock = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 1000, bits: 256)
        .deriveKeyFromPassword(password: _password, nonce: salt);
    final oneTime = await x25519.newKeyPair();
    final oneTimePublic = (await oneTime.extractPublicKey()).bytes;
    final wrap = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: await x25519.sharedSecretKey(
        keyPair: oneTime,
        remotePublicKey: SimplePublicKey(public, type: KeyPairType.x25519),
      ),
      nonce: [...oneTimePublic, ...public],
      info: utf8.encode('destinova chat key'),
    );
    final chatKey = SecretKeyData.random(length: 32).bytes;
    final preview = await aes.encrypt(
      utf8.encode('Hello $id'),
      secretKey: SecretKey(chatKey),
      aad: utf8.encode('destinova:dm-$id'),
    );
    return _Account._(
      id,
      {
        'publicKey': base64.encode(public),
        'privateKey': base64.encode((await aes.encrypt(seed, secretKey: lock)).concatenation()),
        'salt': base64.encode(salt),
        'iterations': 1000,
      },
      jsonEncode({'private': base64.encode(seed), 'public': base64.encode(public)}),
      chatKey,
      {
        'chatId': 'dm-$id',
        'version': 1,
        'key': base64.encode([...oneTimePublic, ...(await aes.encrypt(chatKey, secretKey: wrap)).concatenation()]),
      },
      base64.encode(preview.concatenation()),
    );
  }
}

class _Server {
  _Server(List<_Account> accounts) : accounts = {for (final a in accounts) a.token: a};

  final Map<String, _Account> accounts;

  /// What was asked, as 'token-ana GET /api/me' (without its query).
  final asked = <String>[];
  final sent = <(String, Map<String, dynamic>)>[]; // messages: the channel and what was posted
  final _held = <String, Completer<void>>{};
  /// Paths to refuse, with the status ([failOnce]: only the next time).
  final refused = <String, int>{}, failOnce = <String, int>{};

  /// What the apps waited on for changes: each request's marks.
  final waitedOn = <Map<String, dynamic>>[];

  /// The marks the server gives with your calls, and what the apps are waiting for.
  var callsMark = '1', pingsMark = '1';
  final _waiting = <(Map<String, dynamic>, Completer<http.Response>)>[];

  /// Someone may have pinged you, or the server has restarted: every app waiting hears that its marks changed.
  void changed() {
    callsMark = pingsMark = '${int.parse(pingsMark) + 1}';
    for (final (marks, answer) in _waiting) {
      answer.complete(http.Response(jsonEncode({'marks': {...marks, 'calls': callsMark}}), 200));
    }
    _waiting.clear();
  }

  /// The server everyone is in, and one more of ana's.
  List<Map<String, dynamic>> groups = [
    {'id': 'g', 'name': 'Shared', 'isOwner': false},
    {'id': 'h', 'name': 'Other', 'isOwner': false},
  ];

  /// The channels you can see in each server.
  final channels = {
    for (final id in ['g', 'h']) id: ['main', 'other'],
  };

  /// The ones that aren't text channels.
  final kinds = <String, String>{};

  /// Who's in them.
  var people = <Map<String, dynamic>>[];

  /// The last message of each chat, by channel (a DM's as it was sent, scrambled). The others can't be read.
  final chats = <String, Map<String, dynamic>>{};

  int count(String request) => asked.where((a) => a.endsWith(request)).length;

  /// Requests ending in [request] ('token-ana GET /api/me/keys', or without the token) wait for [release].
  void hold(String request) => _held[request] = Completer<void>();
  void release(String request) => _held.remove(request)?.complete();

  /// The ones waiting now are never answered, the next ones are.
  void forget(String request) => _held.remove(request);

  late final client = MockClient((request) async {
    final path = request.url.path, method = request.method;
    final token = request.headers['authorization']?.substring('Bearer '.length);
    final line = '${token ?? 'nobody'} $method $path';
    asked.add(line);
    for (final MapEntry(:key, :value) in _held.entries.toList()) {
      if (line.endsWith(key)) await value.future;
    }
    if (path == '/api/live') {
      waitedOn.add(jsonDecode(request.url.queryParameters['w']!) as Map<String, dynamic>);
      final wait = Completer<http.Response>();
      _waiting.add((waitedOn.last, wait));
      return wait.future;
    }
    http.Response answer(Object json, [int status = 200]) =>
        http.Response(jsonEncode(json), status, headers: {'content-type': 'application/json; charset=utf-8'});
    if (failOnce.remove(path) ?? refused[path] case final status?) return answer({'error': 'Refused.'}, status);
    if (path == '/api/login') {
      final form = jsonDecode(request.body) as Map<String, dynamic>;
      final account = accounts['token-${form['login']}']!;
      if (form['password'] != _password) return answer({'error': 'Wrong password.'}, 401);
      return answer({'token': account.token, 'user': account.user});
    }
    final me = accounts[token];
    if (me == null) return answer({'error': 'Please sign in again.'}, 401);
    final member = {'id': me.id, 'publicKey': me.stored['publicKey']};
    Map<String, dynamic> group(String id, String name) => {
      'mark': 'mark-$id',
      'group': {
        'id': id,
        'name': name,
        'isOwner': false,
        'inviteCode': '',
        'rooms': <Object>[],
        'members': people,
        // What you may do there is your own.
        'permissions': [if (me.id == 'ana') 'manage_channels'],
        'channels': [
          for (final channel in channels[id]!) {'id': '$id-$channel', 'name': channel, 'kind': kinds['$id-$channel'] ?? 'text'},
        ],
      },
    };
    switch ('$method $path') {
      case 'GET /api/me':
        return answer({
          'user': me.user,
          'admin': false,
          'profile': <String, Object>{},
          'settings': {
            'pinnedDms': ['pinned-by-${me.id}'],
          },
        });
      case 'GET /api/me/keys':
        return answer({'key': me.stored});
      case 'GET /api/me/chat-keys':
        return answer({'keys': [me.wrapped]});
      case 'GET /api/groups':
        return answer({'groups': groups});
      case 'GET /api/groups/g' || 'GET /api/groups/h':
        final id = path.substring(path.length - 1);
        final here = groups.where((g) => g['id'] == id).firstOrNull;
        return here == null ? answer({'error': 'Not found.'}, 404) : answer(group(id, here['name'] as String));
      case 'GET /api/friends':
        return answer({'friends': <Object>[], 'incoming': <Object>[], 'outgoing': <Object>[]});
      case 'GET /api/calls':
        return answer({'calls': <Object>[], 'mark': callsMark, 'pings': pingsMark, 'friends': '1', 'settings': '1'});
      case 'GET /api/dms':
        return answer({
          'dms': [me.dm],
        });
      case 'POST /api/dms':
        return answer({'dm': me.dm});
    }
    if (path == '/api/dms/dm-${me.id}/keys') {
      return answer({
        'members': [member],
        'version': 1,
        'keys': [me.wrapped],
      });
    }
    final channel = path.split('/').elementAtOrNull(3);
    if (method == 'GET' && chats.containsKey(channel) && path.endsWith('/messages')) {
      if (channel!.startsWith('dm-') && channel != 'dm-channel-${me.id}') return answer({'error': 'Not found.'}, 404);
      return answer({
        'channel': channel.startsWith('dm-')
            ? {'name': 'Sam', 'kind': 'dm', 'groupId': 'dm-${me.id}'}
            : {'name': 'main', 'kind': 'server'},
        'messages': [
          {'seq': 5, 'userId': 'sam', 'username': 'sam#0001', 'at': 5, ...chats[channel]!},
        ],
        'mark': 'page-$channel',
        'readSeq': 4,
        'more': true,
      });
    }
    if (method == 'POST' && path.endsWith('/messages')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      sent.add((path.split('/')[3], body));
      return answer({
        'message': {'id': 'm1', 'seq': 1, 'userId': me.id, 'username': me.user['username'], 'at': 9, 'mine': true, ...body},
      });
    }
    return answer(<String, Object>{});
  });
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _Account ana, joe;
  late _Server server;
  AppState? state;

  setUpAll(() async {
    ana = await _Account.make('ana');
    joe = await _Account.make('joe');
  });

  setUp(() {
    server = _Server([ana, joe]);
    for (final name in [
      'destinova/desktop',
      'destinova/mic',
      'destinova/device',
      'destinova/push',
      'destinova/audioRoutes',
      'dexterous.com/flutter/local_notifications',
      'FlutterWebRTC.Method',
      'FlutterWebRTC.Event',
    ]) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
  });

  tearDown(() {
    state?.dispose();
    state = null;
  });

  // On a computer, so nothing asks for a phone's permissions. (Put back before the test ends, as the binding wants.)
  void run(String name, Future<void> Function() body) => test(name, () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await http.runWithClient(body, () => server.client);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  /// Opens the app where ana signed in before ([account] null: nobody did), with the home screen there at once
  /// ([wide] null: not yet).
  Future<AppState> open({String? lastView = 'server', _Account? account, bool? wide = true}) async {
    FlutterSecureStorage.setMockInitialValues({
      if (account != null) ...{'token': account.token, 'e2ee.key': account.saved},
    });
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({
      'server': 'http://test',
      'device': 'd',
      'alerts.notifications': false,
      if (account != null) ...{
        'lastGroup': 'g',
        'lastView': ?lastView,
        'saved.me': jsonEncode(account.user),
        'saved.groups': jsonEncode(server.groups),
      },
    });
    final app = state = await AppState.load();
    if (wide != null) app.wideLayout = wide;
    return app;
  }

  Future<void> until(bool Function() done, {String? reason}) async {
    final waited = Stopwatch()..start();
    while (!done()) {
      if (waited.elapsed > const Duration(seconds: 10)) fail('Never happened: ${reason ?? 'the condition'}');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

  run('the server opens while the keys are still coming, and the DMs come in once, readable', () async {
    server.hold('GET /api/me/keys');
    final app = await open(account: ana);
    await until(() => !app.starting);
    expect(app.group?.id, 'g');
    expect(app.chat?.channelId, 'g-main');
    // Asked for by the start, a call, opening Home and the regular check, all before the keys are there.
    final loads = [for (var i = 0; i < 3; i++) app.loadDms(poll: i > 0)];
    app.openFriends();
    await settle();
    expect(app.dms, isEmpty);
    expect(server.count('GET /api/dms'), 1); // (with who you are: it waits here, unread, for the keys)
    server.release('GET /api/me/keys');
    await Future.wait(loads);
    expect(app.dms.single.lastText, 'Hello ana');
    expect(server.count('GET /api/dms'), 1);
    expect(server.count('GET /api/me/chat-keys'), 1);
    await app.loadDms();
    expect(server.count('GET /api/dms'), 2);
  });

  // (A font loads once per run: each start here has its own.)
  for (final (how, fonts, comes) in [
    ('signed in before', ['caveat', 'comfortaa'], true),
    ('signing in', ['fredoka', 'spacemono'], true),
    ('while the phone is hot', ['lobster', 'marker'], false),
  ]) {
    run('the fonts people picked for their names are there before a page shows them ($how)', () async {
      var came = 0;
      void count() => came++;
      PaintingBinding.instance.systemFonts.addListener(count);
      if (!comes) DeviceHeat.state.value = 2;
      try {
        server.people = [
          for (final (i, font) in [...fonts, fonts.first].indexed) {'id': 'p$i', 'username': 'p$i#0001', 'nameFont': font},
          {'id': 'p9', 'username': 'p9#0001'},
        ];
        final app = await open(account: how == 'signing in' ? null : ana);
        if (how == 'signing in') await app.signIn('ana', _password);
        await until(() => !app.starting && app.dms.isNotEmpty);
        if (comes) await until(() => came >= 2);
        await settle();
        expect(came, comes ? 2 : 0);
      } finally {
        DeviceHeat.state.value = 0;
        PaintingBinding.instance.systemFonts.removeListener(count);
      }
    });
  }

  run('keys that can’t be had leave the DMs locked, not waiting', () async {
    server.refused['/api/me/keys'] = 500;
    final app = await open(account: ana);
    await until(() => app.dms.isNotEmpty);
    expect(app.dms.single.lastText, unreadableText);
    expect(app.api.e2ee.needsPassword, isTrue);
    server.refused.clear();
    expect(await app.unlockEncryption('not the password'), isFalse);
    expect(app.dms.single.lastText, unreadableText);
    expect(await app.unlockEncryption(_password), isTrue);
    expect(app.dms.single.lastText, 'Hello ana');
  });

  for (final (last, wide) in [('server', true), ('server', false), ('friends', true), ('dm:dm-ana', true)]) {
    run('a DM notification that opened the app shows its chat readable (last on $last, wide: $wide)', () async {
      server.hold('GET /api/me/keys');
      final app = await open(account: ana, lastView: last, wide: wide);
      final shown = <(String, String?, bool)>[];
      app.showFromNotification = (target) => shown.add((
        target,
        app.dms.where((d) => 'dm:${d.id}' == target).firstOrNull?.lastText,
        app.api.e2ee.needsPassword,
      ));
      app.alerts.onOpen!('dm:dm-ana');
      await settle();
      expect(shown, isEmpty);
      server.release('GET /api/me/keys');
      await until(() => shown.isNotEmpty);
      await settle();
      expect(shown, [('dm:dm-ana', 'Hello ana', false)]);
      expect(server.count('GET /api/dms'), 1);
    });
  }

  for (final (last, opens) in [('server', 'g-main'), ('dm:dm-ana', 'dm-channel-ana'), ('home', null)]) {
    run('everything there before the main window: your last chat opens with it (last on $last)', () async {
      final app = await open(account: ana, lastView: last, wide: null);
      await until(() => !app.starting && app.dms.isNotEmpty);
      expect(app.chat, isNull);
      app.wideLayout = true; // as the home screen says it while it's being built
      expect(app.chat, isNull);
      await settle();
      expect(app.chat?.channelId, opens);
      // Only then: a chat you close stays closed, whatever the window's size becomes.
      app.closeChannel();
      app
        ..wideLayout = false
        ..wideLayout = true;
      await settle();
      expect(app.chat, isNull);
    });

    run('everything there before a narrow main window: it opens on the list (last on $last)', () async {
      final app = await open(account: ana, lastView: last, wide: null);
      await until(() => !app.starting && app.dms.isNotEmpty);
      app.wideLayout = false;
      await settle();
      expect(app.chat, isNull);
      app.wideLayout = true;
      await settle();
      expect(app.chat, isNull);
    });
  }

  run('the main window there before the DMs: your last DM opens once they are', () async {
    server.hold('GET /api/dms');
    final app = await open(account: ana, lastView: 'dm:dm-ana', wide: null);
    await until(() => server.count('GET /api/dms') == 1);
    await settle();
    app.wideLayout = true;
    await settle();
    expect(app.chat, isNull);
    expect(app.starting, isTrue); // so it shows as loading, not as Friends
    server.release('GET /api/dms');
    await until(() => !app.starting);
    expect(app.chat?.channelId, 'dm-channel-ana');
  });

  run('a server opened before your last DM came keeps what you did there', () async {
    server.hold('GET /api/dms');
    final app = await open(account: ana, lastView: 'dm:dm-ana');
    await until(() => server.count('GET /api/dms') == 1);
    await app.openGroup('h');
    expect(app.chat?.channelId, 'h-main');
    app.closeChannel(); // back to the voice room, say
    server.release('GET /api/dms');
    await until(() => !app.starting && app.dms.isNotEmpty);
    await settle();
    expect(app.group?.id, 'h');
    expect(app.chat, isNull);
  });

  run('a DM sent while the keys are still opening waits for them and goes out encrypted', () async {
    server.hold('GET /api/me/keys');
    final app = await open(account: ana);
    await until(() => !app.starting);
    final sending = app.sendDm('sam', 'Private words');
    final opening = app.messageUser('sam');
    await settle();
    expect(server.count('POST /api/dms'), 0);
    server.release('GET /api/me/keys');
    await sending;
    final (channel, body) = server.sent.single;
    expect(channel, 'dm-channel-ana');
    expect(body.containsKey('text'), isFalse);
    expect(jsonEncode(body), isNot(contains('Private words')));
    expect(await app.api.e2ee.decryptText('dm-ana', 1, body['cipher'] as String), 'Private words');
    expect((await opening).lastText, 'Hello ana');
    expect(app.chat?.channelId, 'dm-channel-ana');
  });

  run('signing out while the keys are opening drops them, and the next account waits only for its own', () async {
    server.hold('token-ana GET /api/me/keys');
    server.hold('token-ana GET /api/me/chat-keys');
    final app = await open(account: ana);
    await until(() => !app.starting);
    final old = app.loadDms();
    final message = expectLater(app.sendDm('sam', 'Private words'), throwsA(isA<ApiException>()));
    await app.signOut();
    expect(app.signedIn, isFalse);
    await app.signIn('joe', _password);
    expect(app.user?.id, 'joe');
    await until(() => app.dms.isNotEmpty);
    expect(app.dms.single.lastText, 'Hello joe');
    // Ana's answers arrive only now.
    server.release('token-ana GET /api/me/keys');
    server.release('token-ana GET /api/me/chat-keys');
    await old;
    await message;
    await settle();
    expect(app.dms.single.id, 'dm-joe');
    expect(app.api.e2ee.unlocked, isTrue);
    expect(await app.api.e2ee.decryptText('dm-ana', 1, ana.preview), isNull);
    expect(server.sent, isEmpty);
    expect(server.count('token-ana GET /api/dms'), 1); // only with who she is, as the app opened
  });

  run('your DMs are asked for with who you are, and shown only after that', () async {
    server.hold('GET /api/me');
    final app = await open(account: ana, lastView: 'home');
    await until(() => server.count('GET /api/dms') == 1);
    await settle();
    expect(app.dms, isEmpty);
    expect(app.dmsComing, isTrue);
    server.release('GET /api/me');
    await until(() => !app.starting && app.dms.isNotEmpty);
    await settle();
    expect(app.dms.single.lastText, 'Hello ana');
    expect(server.count('GET /api/dms'), 1);
  });

  run('DMs asked for early that fail, or never come, come the usual way', () async {
    server.failOnce['/api/dms'] = 502;
    var app = await open(account: ana, lastView: 'dm:dm-ana');
    await until(() => !app.starting);
    expect(app.dms.single.lastText, 'Hello ana');
    expect(app.chat?.channelId, 'dm-channel-ana');
    expect(server.count('GET /api/dms'), 2);
    app.dispose();
    state = null;

    server.asked.clear();
    server.hold('GET /api/dms');
    app = await open(account: ana, lastView: 'home');
    await until(() => server.count('GET /api/calls') == 1 && app.api.e2ee.unlocked);
    server.forget('GET /api/dms');
    await settle();
    expect(app.dms, isEmpty);
    await app.loadDms(poll: true); // the regular check
    expect(app.dms.single.lastText, 'Hello ana');
    expect(server.count('GET /api/dms'), 2);
  });

  run('DMs still on their way when you sign out are never shown or opened for the next account', () async {
    // (On its way itself, and there but waiting for the keys.)
    for (final held in ['GET /api/dms', 'GET /api/me/keys']) {
      server = _Server([ana, joe])
        ..hold('token-ana GET /api/me')
        ..hold('token-ana $held');
      final app = await open(account: ana);
      await until(() => server.count('token-ana GET /api/dms') == 1);
      await settle();
      await app.signOut();
      final shown = <String>{};
      app.addListener(() => shown.addAll([for (final d in app.dms) d.id]));
      await app.signIn('joe', _password);
      await until(() => app.dms.isNotEmpty && !app.starting);
      server
        ..release('token-ana $held')
        ..release('token-ana GET /api/me');
      await settle();
      await app.loadDms();
      expect(shown, {'dm-joe'});
      expect(app.dms.single.lastText, 'Hello joe');
      expect(app.api.e2ee.chatOf('dm-channel-joe'), 'dm-joe');
      expect(app.api.e2ee.chatOf('dm-channel-ana'), isNull); // never looked at with joe's keys
      expect(server.count('token-ana GET /api/dms'), 1);
      expect(server.count('token-joe GET /api/dms'), 2);
      app.dispose();
      state = null;
    }
  });

  /// Everything drawn while [app] opens: the server shown at each change.
  List<String?> watch(AppState app) {
    final shown = <String?>[];
    app.addListener(() => shown.add(app.group?.id));
    return shown;
  }

  run('the servers and the last one open are asked for with who you are, once, and shown only after that', () async {
    server.hold('GET /api/me');
    final app = await open(account: ana);
    final shown = watch(app);
    await until(() => server.count('GET /api/groups/g') == 1);
    await settle();
    expect(server.count('GET /api/groups'), 1);
    expect(app.starting, isTrue);
    expect(app.group, isNull);
    expect(app.chat, isNull);
    server.release('GET /api/me');
    await until(() => !app.starting);
    expect(app.group?.id, 'g');
    expect(app.group?.permissions.contains('manage_channels'), isTrue);
    expect(app.chat?.channelId, 'g-main');
    await settle();
    expect(shown.toSet(), {null, 'g'});
    expect(server.count('GET /api/groups'), 1);
    expect(server.count('GET /api/groups/g'), 1);
    // Your settings came with who you are.
    expect(server.count('GET /api/me'), 1);
    expect(app.pinnedDms, contains('pinned-by-ana'));
    // The answer's own mark is what it waits on for changes, so the same server isn't fetched and drawn again.
    await until(() => server.waitedOn.any((marks) => marks['group:g'] == 'mark-g'));
  });

  run('nothing of a sign-in that’s over is shown, and it says so once', () async {
    for (final first in ['GET /api/me', 'GET /api/groups', 'GET /api/dms']) {
      server = _Server([joe])..hold(first);
      final app = await open(account: ana);
      final shown = watch(app);
      final notes = <String?>[];
      app.addListener(() => notes.add(app.signInNote));
      await settle();
      server.release(first);
      await until(() => !app.signedIn && !app.starting);
      await settle();
      expect(shown.toSet(), {null});
      expect(app.groups, isEmpty);
      expect(app.dms, isEmpty);
      expect(app.user, isNull);
      expect(app.signInNote, isNotNull);
      expect(notes.nonNulls.toSet(), hasLength(1));
      expect(app.api.e2ee.unlocked, isFalse);
      app.dispose();
      state = null;
    }
  });

  run('an answer for the account that was signed in before never shows for the next one', () async {
    server
      ..hold('token-ana GET /api/me')
      ..hold('token-ana GET /api/groups')
      ..hold('token-ana GET /api/groups/g');
    final app = await open(account: ana);
    await until(() => server.count('token-ana GET /api/groups/g') == 1);
    await app.signOut();
    await app.signIn('joe', _password);
    await until(() => app.group?.id == 'g');
    server
      ..release('token-ana GET /api/me')
      ..release('token-ana GET /api/groups')
      ..release('token-ana GET /api/groups/g');
    await settle();
    expect(app.user?.id, 'joe');
    expect(app.group?.permissions.contains('manage_channels'), isFalse);
    app.closeGroup();
    await app.openGroup('g'); // from the copy kept in memory
    expect(app.group?.permissions.contains('manage_channels'), isFalse);
  });

  run('without the last server any more, the first one opens', () async {
    final app = await open(account: ana);
    server.groups = [server.groups.last];
    final shown = watch(app);
    await until(() => !app.starting);
    expect(app.group?.id, 'h');
    expect(shown.toSet(), {null, 'h'});
  });

  run('early requests that fail are made again', () async {
    server.failOnce.addAll({'/api/groups': 502, '/api/groups/g': 502});
    final app = await open(account: ana);
    await until(() => !app.starting);
    expect(app.group?.id, 'g');
    expect(app.reconnecting, isFalse);
    expect(server.count('GET /api/groups'), 2);
    expect(server.count('GET /api/groups/g'), 2);
  });

  run('a server joined while the app was starting isn’t lost to the early answer', () async {
    server.hold('GET /api/me');
    final app = await open(account: ana);
    await until(() => server.count('GET /api/groups') == 1);
    server.groups = [...server.groups, {'id': 'n', 'name': 'New', 'isOwner': true}];
    await app.refreshGroups();
    server.release('GET /api/me');
    await until(() => !app.starting);
    expect(app.groups.map((g) => g.id), ['g', 'h', 'n']);
    expect(app.group?.id, 'g');
  });

  run('signing in opens the servers while the password still opens the keys, then the DMs come in readable', () async {
    server.hold('GET /api/me/keys');
    final app = await open();
    await until(() => !app.starting);
    expect(app.dmsComing, isFalse);
    var done = false;
    final signingIn = app.signIn('ana', _password).then((_) => done = true);
    await until(() => app.group != null && !app.starting);
    expect(app.group?.id, 'g');
    expect(app.chat?.channelId, 'g-main');
    app.openFriends();
    await settle();
    expect(app.dms, isEmpty);
    expect(app.dmsComing, isTrue);
    expect(done, isFalse);
    expect(server.count('GET /api/dms'), 0);
    server.release('GET /api/me/keys');
    await signingIn;
    expect(app.dms.single.lastText, 'Hello ana');
    expect(app.dmsComing, isFalse);
    expect(server.count('GET /api/dms'), 1);
    expect(server.count('GET /api/me'), 1);
    expect(app.pinnedDms, contains('pinned-by-ana'));
    expect(await const FlutterSecureStorage().read(key: 'e2ee.key'), isNotNull);
  });

  run('the DM list never says there are none before the first answer', () async {
    for (final request in ['GET /api/me', 'GET /api/me/keys', 'GET /api/dms']) {
      server.hold(request);
    }
    final app = await open(account: ana, lastView: 'home');
    final empty = <bool>[app.dms.isEmpty && !app.dmsComing];
    app.addListener(() => empty.add(app.dms.isEmpty && !app.dmsComing));
    for (final request in ['GET /api/me', 'GET /api/me/keys', 'GET /api/dms']) {
      await settle();
      expect(app.dms, isEmpty);
      empty.add(!app.dmsComing);
      server.release(request);
    }
    await until(() => app.dms.isNotEmpty);
    expect(empty, isNot(contains(true)));
    expect(app.dmsComing, isFalse);
  });

  run('signing out while the password opens the keys keeps none of them', () async {
    server.hold('GET /api/me/keys');
    final app = await open();
    await until(() => !app.starting);
    for (final late in [false, true]) {
      final signingIn = app.signIn('ana', _password);
      await until(() => app.group != null && !app.starting);
      if (late) {
        // The server has answered, the password is at work.
        server.release('GET /api/me/keys');
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await app.signOut();
      if (!late) {
        server
          ..release('GET /api/me/keys')
          ..hold('GET /api/me/keys');
      }
      await signingIn;
      await settle();
      expect(app.signedIn, isFalse);
      expect(app.group, isNull);
      expect(app.dms, isEmpty);
      expect(app.dmsComing, isFalse);
      expect(app.api.e2ee.unlocked, isFalse);
      expect(await const FlutterSecureStorage().read(key: 'e2ee.key'), isNull);
      expect(await const FlutterSecureStorage().read(key: 'token'), isNull);
    }
    expect(server.count('GET /api/dms'), 0);
  });

  run('a wrong password signs nobody in and asks for nothing', () async {
    final app = await open();
    await until(() => !app.starting);
    server.asked.clear();
    await expectLater(app.signIn('ana', 'not the password'), throwsA(isA<ApiException>()));
    expect(app.signedIn, isFalse);
    expect(server.asked, ['nobody POST /api/login']);
  });

  run('signing in when the check of who you are fails still opens the app, and asks for the settings', () async {
    server.failOnce['/api/me'] = 502;
    final app = await open();
    await until(() => !app.starting);
    await app.signIn('ana', _password);
    await settle();
    expect(app.group?.id, 'g');
    expect(app.admin, isFalse);
    expect(server.count('GET /api/me'), 2);
    expect(app.pinnedDms, contains('pinned-by-ana'));
  });

  run('a new pings mark with the same servers redraws nothing, a mention still shows', () async {
    final app = await open(account: ana);
    await until(() => !app.starting && app.dms.isNotEmpty && server.waitedOn.isNotEmpty);
    await settle();
    var drawn = 0;
    app.addListener(() => drawn++);
    int asked() => server.count('GET /api/groups');
    // The server has restarted, say.
    final before = asked(), waits = server.waitedOn.length;
    server.changed();
    await until(() => asked() > before && server.waitedOn.length > waits);
    await settle();
    expect(drawn, 0);
    // A server let go meanwhile is fetched ahead again.
    expect(server.count('GET /api/groups/h'), 1);
    final trims = server.count('GET /api/groups/h');
    MemoryTrim.trimRequests.value++;
    server.changed();
    await until(() => server.count('GET /api/groups/h') > trims);
    await settle();
    expect(drawn, 0);

    final unread = app.alerts.count;
    server.groups[1]['mentions'] = 2;
    server.changed();
    await until(() => app.groups[1].mentions == 2);
    expect(drawn, greaterThan(0));
    expect(app.alerts.count, unread + 2);
  });

  group('your last chat on a computer or tablet', () {
    setUp(() {
      server.chats.addAll({
        for (final g in ['g', 'h'])
          for (final c in ['main', 'other', 'play']) '$g-$c': {'id': 'm-$g-$c', 'text': 'hello in $g-$c'},
        'dm-channel-ana': {'id': 'm-dm', 'text': '', 'cipher': ana.preview, 'enc': 1},
      });
    });
    tearDown(ChatCache.clear);

    String messages(String channel) => 'GET /api/channels/$channel/messages';
    int allMessages() => server.asked.where((a) => a.endsWith('/messages')).length;

    /// Closes the app and opens it again with what it kept on the device, while the server doesn't say yet who you are.
    /// (The Windows app's home screen isn't there yet either.)
    Future<AppState> reopen(AppState app, {Map<String, Object> changed = const {}}) async {
      final kept = {for (final k in app.prefs.getKeys()) k: app.prefs.get(k)!, ...changed};
      app.dispose();
      state = null;
      server
        ..asked.clear()
        ..hold('GET /api/me');
      FlutterSecureStorage.setMockInitialValues({'token': ana.token, 'e2ee.key': ana.saved});
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues(kept);
      return state = await AppState.load();
    }

    Future<void> ready(AppState app) async {
      await until(() => !app.starting && app.dms.isNotEmpty && (app.chat?.loaded ?? true), reason: 'the app opened');
      await settle();
    }

    run('a server’s chat is asked for with who you are, once, and opens with what’s new in it', () async {
      var app = await open(account: ana);
      await ready(app);
      app.openChannel(app.group!.channels.last);
      await ready(app);
      server.chats['g-other'] = {'id': 'm-new', 'text': 'written meanwhile'};
      app = await reopen(app);
      await until(() => server.count(messages('g-other')) == 1, reason: 'the chat was asked for early');
      await settle();
      expect(app.chat, isNull); // nothing of it before the server says who you are
      server.release('GET /api/me');
      await until(() => app.group != null);
      app.wideLayout = true; // (the home screen)
      await until(() => app.chat?.messages.lastOrNull?.text == 'written meanwhile');
      expect(app.chat?.channelId, 'g-other');
      await ready(app);
      expect(allMessages(), 1);
      await until(() => server.waitedOn.any((m) => m['channel:g-other'] == 'page-g-other')); // and it goes on from there
    });

    run('a DM is asked for with who you are, once, and opens with what’s new in it', () async {
      var app = await open(account: ana);
      await ready(app);
      app.openDmChat(app.dms.single);
      await ready(app);
      app = await reopen(app);
      await until(() => server.count(messages('dm-channel-ana')) == 1, reason: 'the chat was asked for early');
      app.wideLayout = true;
      await settle();
      expect(app.chat, isNull);
      server.release('GET /api/me');
      await until(() => app.chat?.messages.lastOrNull?.text == 'Hello ana');
      await ready(app);
      expect(allMessages(), 1);
      // A DM that has gone from the list isn't asked for again.
      app.closeChannel();
      server.accounts[ana.token] = joe; // (a list without it)
      await app.loadDms();
      await settle();
      expect(jsonDecode(app.prefs.getString('saved.dmChannels')!), isNot(contains('dm-ana')));
    });

    run('it isn’t asked for where it doesn’t open: a server with COM, one you left, a narrow window', () async {
      var app = await open(account: ana);
      await ready(app);
      expect(app.chat?.channelId, 'g-main');

      // Narrow: a phone's layout, which opens on the server's channels.
      app.wideLayout = false;
      app = await reopen(app);
      await settle();
      expect(allMessages(), 0);
      app.wideLayout = false;
      server.release('GET /api/me');
      await ready(app);
      expect(allMessages(), 0);

      // Wide again, and a server you're no longer in.
      app.wideLayout = true;
      final both = server.groups;
      server.groups = [both.last];
      app = await reopen(app, changed: {'saved.groups': jsonEncode(server.groups)});
      await settle();
      expect(allMessages(), 0);
      app.wideLayout = true;
      server.release('GET /api/me');
      await until(() => app.chat?.channelId == 'h-main');
      await ready(app);
      expect(allMessages(), 1);

      // COM opens on Play, whatever was open last.
      server.groups = both;
      server.channels['h'] = ['main', 'play'];
      server.kinds['h-play'] = 'com';
      app = await reopen(app);
      app.wideLayout = true;
      server.release('GET /api/me');
      await until(() => app.chat?.channelId == 'h-play');
      await ready(app);
      app.openChannel(app.group!.channels.first);
      await ready(app);
      expect(app.prefs.getString('lastChannel.h'), 'h-main');
      app = await reopen(app);
      await settle();
      expect(allMessages(), 0);
      app.wideLayout = true;
      server.release('GET /api/me');
      await until(() => app.chat?.channelId == 'h-play');
      await ready(app);
      expect(allMessages(), 1);

      // And the server without it again.
      await app.openGroup('g');
      await ready(app);
      app = await reopen(app);
      await until(() => server.count(messages('g-main')) == 1, reason: 'the chat was asked for early');
      expect(allMessages(), 1);
    });

    run('a chat asked for early is never shown once you signed out, or when the sign-in is over', () async {
      for (final over in [false, true]) {
        var app = await open(account: ana);
        await ready(app);
        server.hold(messages('g-main'));
        app = await reopen(app);
        app.wideLayout = true;
        await until(() => server.count(messages('g-main')) == 1, reason: 'the chat was asked for early');
        if (over) {
          server.accounts.remove(ana.token);
          server.release('GET /api/me');
          await until(() => !app.signedIn);
        } else {
          await app.signOut();
          server.release('GET /api/me');
        }
        expect(app.prefs.containsKey('saved.opensLast'), isFalse);
        server.chats['g-main'] = {'id': 'm-joe', 'text': 'for joe'};
        await app.signIn('joe', _password);
        await until(() => server.count('token-joe ${messages('g-main')}') == 1);
        server.release(messages('g-main')); // both answers now
        await until(() => app.chat?.loaded ?? false);
        await ready(app);
        expect(app.chat!.messages.single.text, 'for joe');
        app.dispose();
        state = null;
        server = _Server([ana, joe])..chats['g-main'] = {'id': 'm-g', 'text': 'hello'};
      }
    });

    run('a chat asked for early that fails is asked for again as it opens', () async {
      var app = await open(account: ana);
      await ready(app);
      server.failOnce['/api/channels/g-main/messages'] = 502;
      app = await reopen(app);
      app.wideLayout = true;
      await until(() => allMessages() == 1);
      server.release('GET /api/me');
      await until(() => app.chat?.messages.lastOrNull?.text == 'hello in g-main');
      expect(allMessages(), 2);
    });

    for (final wide in [true, false]) {
      test(wide ? 'a tablet asks for it, but not when a notification opened the app' : 'a phone doesn’t ask for it', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final view = binding.platformDispatcher.views.first;
        if (wide) view.physicalSize = view.physicalSize * 2;
        const push = MethodChannel('destinova/push');
        String? tapped;
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
            push, (call) async => call.method == 'takeOpened' ? tapped : null);
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          (call) async => call.method == 'requestPermissions' ? {17: 1} : 1,
        );
        try {
          await http.runWithClient(() async {
            var app = await open(account: ana, wide: null);
            expect(app.wideLayout, wide);
            await ready(app);
            if (!wide) {
              app.openChannel(app.group!.channels.first);
              await ready(app);
              app.closeChannel();
            }
            app = await reopen(app);
            await settle();
            expect(allMessages(), wide ? 1 : 0);
            server.release('GET /api/me');
            await ready(app);
            expect(app.chat?.channelId, wide ? 'g-main' : null);
            expect(allMessages(), wide ? 1 : 0);
            if (!wide) return;

            tapped = 'group:h:h-other:m-h-other';
            app = await reopen(app);
            app.showFromNotification = app.openTarget;
            await until(() => allMessages() > 0);
            server.release('GET /api/me');
            await until(() => app.chat?.channelId == 'h-other');
            await ready(app);
            expect(server.count(messages('g-main')), 0);
            expect(allMessages(), 1);
          }, () => server.client);
        } finally {
          debugDefaultTargetPlatformOverride = null;
          view.resetPhysicalSize();
          binding.defaultBinaryMessenger.setMockMethodCallHandler(push, null);
        }
      });
    }
  });

  group('a tapped notification opens the app', () {
    const push = MethodChannel('destinova/push');
    // The push the phone says opened the app, each time it's asked (the last one from then on).
    late List<FutureOr<String?>> launched;
    var asks = 0;

    setUp(() {
      launched = [null];
      asks = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(push, (call) async {
        if (call.method != 'takeOpened') return null;
        return asks < launched.length ? launched[asks++] : null;
      });
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async => call.method == 'requestPermissions' ? {17: 1} : 1,
      );
      server.chats.addAll({
        'g-main': {'id': 'm-g', 'text': 'hello in g'},
        'h-main': {'id': 'm-h', 'text': 'hello in h'},
        'h-other': {'id': 'm-other', 'text': 'hello elsewhere'},
        'dm-channel-ana': {'id': 'm-dm', 'text': '', 'cipher': ana.preview, 'enc': 1},
      });
    });
    tearDown(() {
      ChatCache.clear();
      ChatCache.prefs = null;
      push.setMethodCallHandler(null);
    });

    Future<void> tap(String target) => binding.defaultBinaryMessenger
        .handlePlatformMessage(push.name, push.codec.encodeMethodCall(MethodCall('opened', target)), (_) {});

    void phone(String name, Future<void> Function() body, {TargetPlatform on = TargetPlatform.android}) =>
        test(name, () async {
          debugDefaultTargetPlatformOverride = on;
          try {
            await http.runWithClient(body, () => server.client);
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });

    /// Opens the app signed in as ana, with a home screen that opens what's tapped. Gives what it was told to open.
    Future<(AppState, List<String>)> start({String? lastView = 'server', bool wide = false}) async {
      final app = await open(account: ana, lastView: lastView, wide: wide);
      final opened = <String>[];
      app.showFromNotification = (target) {
        opened.add(target);
        app.openTarget(target);
      };
      return (app, opened);
    }

    for (final on in [TargetPlatform.android, TargetPlatform.iOS]) {
      phone('a mention’s server and messages are asked for with who you are, and don’t wait for your DMs', () async {
        launched = ['group:h:h-main:m-h'];
        server
          ..hold('GET /api/me')
          ..hold('GET /api/dms');
        final (app, opened) = await start();
        final shown = watch(app);
        await until(() => server.count('GET /api/channels/h-main/messages') == 1);
        await until(() => server.count('GET /api/groups/h') == 1);
        await settle();
        expect(opened, isEmpty);
        expect(app.chat, isNull);
        expect(shown.toSet().difference({null}), isEmpty);
        server.release('GET /api/me');
        await until(() => app.chat?.messages.firstOrNull?.text == 'hello in h' && app.chat?.focusId == 'm-h');
        expect(opened, ['group:h:h-main:m-h']);
        expect(app.group?.id, 'h');
        expect(shown.toSet().difference({null}), {'h'}); // not your last server first
        expect(server.count('GET /api/channels/g-main/messages'), 0);
        server.release('GET /api/dms');
        await until(() => app.dms.isNotEmpty && !app.starting);
        await settle();
        // Each once, and it goes on waiting from there.
        expect(server.count('GET /api/groups/h'), 1);
        expect(server.count('GET /api/channels/h-main/messages'), 1);
        await until(() => server.waitedOn.any((m) => m['group:h'] == 'mark-h' && m['channel:h-main'] == 'page-h-main'));
        expect(opened, hasLength(1));
        expect(app.chat?.channelId, 'h-main');
      }, on: on);
    }

    phone('the app is still opening until your DMs and the tapped chat’s new messages are there', () async {
      launched = ['group:h:h-main:m-h'];
      var (app, _) = await start();
      expect(app.opening, isTrue);
      await until(() => !app.opening);
      expect(app.starting, isFalse);
      expect(app.dms, isNotEmpty);
      expect(app.chat?.messages.firstOrNull?.text, 'hello in h');
      await until(() => server.waitedOn.any((m) => m.containsKey('channel:h-main')));

      // Opened again: the chat shows what was kept of it, and what's new is still coming.
      app.dispose();
      server.chats['h-main'] = {'id': 'm-new', 'text': 'new in h'};
      server
        ..hold('GET /api/channels/h-main/messages')
        ..hold('GET /api/dms');
      asks = 0;
      (app, _) = await start();
      await until(() => !app.starting && app.chat != null);
      server.release('GET /api/channels/h-main/messages');
      await until(() => app.chat!.messages.last.text == 'new in h');
      expect(app.opening, isTrue); // (your DMs)
      server
        ..release('GET /api/dms')
        ..hold('GET /api/channels/h-other/messages');
      await until(() => !app.opening);
      app.openChannel(app.group!.channels.last);
      expect(app.opening, isTrue);
      server.release('GET /api/channels/h-other/messages');
      await until(() => !app.opening);
      expect(app.chat!.messages.last.text, 'hello elsewhere');
    });

    phone('a call answered from its notification has the voice engine started while the app opens', () async {
      final before = audioEngineWanted;
      addTearDown(() => audioEngineWanted = before);
      audioEngineWanted = Completer();
      server.hold('GET /api/me');
      final (app, _) = await start();
      app.alerts.onCallButton!('dm-ana', false); // turned down
      expect(audioEngineWanted.isCompleted, isFalse);
      app.alerts.onCallButton!('dm-ana', true);
      expect(audioEngineWanted.isCompleted, isTrue);
      server.release('GET /api/me');
      await until(() => !app.starting);
    });

    phone('an app that can’t load, or has nobody signed in, isn’t opening', () async {
      server.failOnce['/api/me'] = 503;
      final (app, _) = await start();
      await until(() => !app.opening);
      expect(app.reconnecting, isTrue);
      app.dispose();
      final out = await open(wide: false);
      expect(out.opening, isFalse);
    });

    phone('a DM’s messages are asked for with who you are once its channel is known, and open readable', () async {
      final (first, _) = await start();
      await until(() => first.dms.isNotEmpty && !first.starting);
      final kept = first.prefs.getString('saved.dmChannels');
      expect(jsonDecode(kept!), {'dm-ana': 'dm-channel-ana'});
      first.dispose();
      state = null;
      server.asked.clear();

      for (final known in [true, false]) {
        launched = ['dm:dm-ana'];
        asks = 0;
        server
          ..hold('GET /api/me')
          ..hold('GET /api/me/keys');
        FlutterSecureStorage.setMockInitialValues({'token': ana.token, 'e2ee.key': ana.saved});
        SharedPreferences.resetStatic();
        SharedPreferences.setMockInitialValues({
          'server': 'http://test',
          'device': 'd',
          'alerts.notifications': false,
          'saved.me': jsonEncode(ana.user),
          'saved.groups': jsonEncode(server.groups),
          if (known) 'saved.dmChannels': kept,
        });
        final app = state = await AppState.load();
        app.wideLayout = false;
        final opened = <(String, String?)>[];
        app.showFromNotification = (target) {
          opened.add((target, app.dms.firstOrNull?.lastText));
          app.openTarget(target);
        };
        await until(() => server.count('GET /api/dms') == 1);
        await settle();
        expect(server.count('GET /api/channels/dm-channel-ana/messages'), known ? 1 : 0);
        server.release('GET /api/me');
        await settle();
        expect(opened, isEmpty); // not before your keys are open
        server.release('GET /api/me/keys');
        await until(() => app.chat?.messages.firstOrNull?.text == 'Hello ana');
        await until(() => !app.starting);
        await settle();
        expect(opened, [('dm:dm-ana', 'Hello ana')]);
        expect(app.showFriends, isTrue);
        expect(server.count('GET /api/dms'), 1);
        expect(server.count('GET /api/channels/dm-channel-ana/messages'), 1);
        await app.signOut();
        expect(app.prefs.containsKey('saved.dmChannels'), isFalse);
        app.dispose();
        state = null;
        server.asked.clear();
      }
    });

    phone('the newest of two taps opens, in its own server', () async {
      launched = ['group:g:g-main:m-g'];
      server.hold('GET /api/me');
      final (app, opened) = await start();
      await until(() => server.count('GET /api/channels/g-main/messages') == 1);
      await tap('group:h:h-other:m-other');
      await until(() => server.count('GET /api/channels/h-other/messages') == 1);
      server.release('GET /api/me');
      await until(() => app.chat?.messages.firstOrNull?.text == 'hello elsewhere' && !app.starting);
      await settle();
      expect(opened, ['group:h:h-other:m-other']);
      expect(app.group?.id, 'h');
      expect(app.group?.name, 'Other');
      expect(app.chat?.channelId, 'h-other');

      // And one tapped while the app goes on opening.
      await tap('group:g:g-main:m-g');
      await until(() => app.chat?.messages.firstOrNull?.text == 'hello in g');
      expect(app.group?.id, 'g');
      expect(app.group?.name, 'Shared');
    });

    phone('a DM tapped after a mention opened the app is the one that opens', () async {
      launched = ['group:h:h-main:m-h'];
      server
        ..hold('GET /api/me')
        ..hold('GET /api/groups/h');
      final (app, _) = await start();
      await until(() => server.count('GET /api/groups/h') == 1);
      server.release('GET /api/me');
      await until(() => server.count('GET /api/calls') > 0);
      await tap('dm:dm-ana');
      await until(() => app.chat?.channelId == 'dm-channel-ana');
      server.release('GET /api/groups/h');
      await until(() => !app.starting);
      await settle();
      expect(app.chat?.channelId, 'dm-channel-ana');
      expect(app.showFriends, isTrue);
    });

    phone('nothing shows when the sign-in is over', () async {
      launched = ['group:h:h-main:m-h'];
      server = _Server([joe])..hold('GET /api/me');
      final (app, opened) = await start();
      final shown = watch(app);
      await settle();
      server.release('GET /api/me');
      await until(() => !app.signedIn && !app.starting);
      await settle();
      expect(opened, isEmpty);
      expect(shown.toSet().difference({null}), isEmpty);
      expect(app.chat, isNull);
      expect(app.signInNote, isNotNull);
    });

    phone('signing out drops what was asked for: the next account gets its own', () async {
      launched = ['group:h:h-main:m-h'];
      final early = ['GET /api/me', 'GET /api/groups/h', 'GET /api/channels/h-main/messages'];
      for (final request in early) {
        server.hold('token-ana $request');
      }
      final (app, opened) = await start();
      await until(() => server.count(early.last) == 1 && server.count(early[1]) == 1);
      await app.signOut();
      await app.signIn('joe', _password);
      await until(() => app.group?.id == 'g' && !app.starting);
      for (final request in early) {
        server.release('token-ana $request');
      }
      await settle();
      expect(opened, isEmpty);
      expect(app.user?.id, 'joe');
      app.openTarget('group:h:h-main:m-h');
      await until(() => app.chat?.channelId == 'h-main' && app.chat!.loaded);
      expect(app.group?.permissions.contains('manage_channels'), isFalse); // that was ana's
      expect(server.count('token-joe GET /api/channels/h-main/messages'), 1);
    });

    phone('a server still opening for the last account doesn’t hold up the next one', () async {
      launched = ['group:h:h-main:m-h'];
      server.hold('token-ana GET /api/groups/h');
      final (app, opened) = await start();
      await until(() => opened.isNotEmpty);
      await app.signOut();
      await app.signIn('joe', _password);
      await until(() => app.group?.id == 'g' && !app.starting);
      server.release('token-ana GET /api/groups/h');
      await settle();
      expect(app.group?.id, 'g');
      expect(app.chat, isNull);
    });

    phone('a phone that never says what opened the app doesn’t hold it up', () async {
      launched = [Completer<String?>().future];
      final (app, opened) = await start();
      await until(() => !app.starting && app.dms.isNotEmpty);
      expect(app.group?.id, 'g');
      expect(opened, isEmpty);
    });

    phone('an iPhone that says it late still opens it', () async {
      for (final told in [true, false]) {
        // Told by itself, or only when asked again.
        launched = told ? [null] : [null, 'group:h:h-main:m-h'];
        asks = 0;
        server.hold('GET /api/dms');
        final (app, opened) = await start();
        await until(() => app.group?.id == 'g');
        if (told) await tap('group:h:h-main:m-h');
        if (!told) server.release('GET /api/dms');
        await until(() => app.chat?.messages.firstOrNull?.text == 'hello in h');
        server.release('GET /api/dms');
        await until(() => app.dms.isNotEmpty && !app.starting);
        await settle();
        expect(opened, ['group:h:h-main:m-h']);
        expect(asks, told ? 1 : 2);
        app.dispose();
        state = null;
      }
    }, on: TargetPlatform.iOS);

    phone('what failed early is asked for again', () async {
      launched = ['group:h:h-main:m-h'];
      server.failOnce.addAll({'/api/groups/h': 502, '/api/channels/h-main/messages': 502});
      final (app, _) = await start();
      await until(() => app.chat?.messages.firstOrNull?.text == 'hello in h' && !app.starting);
      expect(server.count('GET /api/groups/h'), 2);
      expect(server.count('GET /api/channels/h-main/messages'), 2);

      app.dispose();
      state = null;
      launched = ['dm:dm-ana'];
      asks = 0;
      server.failOnce['/api/dms'] = 502;
      final (again, _) = await start();
      await until(() => again.chat?.messages.firstOrNull?.text == 'Hello ana' && !again.starting);
    });

    phone('an answer from too long ago is asked for again', () async {
      AskedEarly.lasts = Duration.zero;
      addTearDown(() => AskedEarly.lasts = const Duration(seconds: 10));
      launched = ['group:h:h-main:m-h'];
      server.hold('GET /api/me');
      final (app, _) = await start();
      await until(() => server.count('GET /api/channels/h-main/messages') == 1);
      await settle();
      server.release('GET /api/me');
      await until(() => app.chat?.messages.firstOrNull?.text == 'hello in h');
      expect(server.count('GET /api/channels/h-main/messages'), 2);
      expect(server.count('GET /api/groups/h'), 2);
    });

    for (final (target, what) in [('group:gone:x:m', 'mention'), ('group:gone', 'server')]) {
      phone('a $what of a server you’re no longer in leaves your last one', () async {
        launched = [target];
        server.hold('GET /api/groups/gone');
        final (app, opened) = await start();
        await until(() => opened.isNotEmpty && server.count('GET /api/groups/gone') == 1);
        await until(() => app.dms.isNotEmpty);
        await settle();
        expect(app.starting, isTrue); // so it shows as loading, not as if you had no servers
        expect(app.group, isNull);
        server.refused['/api/groups/gone'] = 404;
        server.release('GET /api/groups/gone');
        await until(() => !app.starting);
        expect(app.group?.id, 'g');
        expect(app.chat, isNull); // (a phone: on its channels)
      });
    }

    phone('a channel you can’t see any more leaves you in its server', () async {
      launched = ['group:h:secret:m'];
      final (app, opened) = await start();
      await until(() => opened.isNotEmpty && !app.starting);
      await settle();
      expect(app.group?.id, 'h');
      expect(app.chat, isNull);
    });

    phone('on a tablet a mention isn’t replaced by your last DM', () async {
      launched = ['group:h:h-main:m-h'];
      server.hold('GET /api/groups/h');
      final (app, _) = await start(lastView: 'dm:dm-ana', wide: true);
      await until(() => app.dms.isNotEmpty);
      await settle();
      expect(app.chat, isNull);
      server.release('GET /api/groups/h');
      await until(() => !app.starting);
      await until(() => app.chat?.loaded ?? false);
      expect(app.chat?.channelId, 'h-main');
      expect(app.showFriends, isFalse);
    });

    phone('while the app runs, a channel it knows shows before any answer', () async {
      final (app, _) = await start();
      await until(() => !app.starting && server.count('GET /api/groups/h') == 1);
      await settle(); // (the other server has been fetched ahead)
      server.asked.clear();
      server
        ..hold('GET /api/groups/h')
        ..hold('GET /api/channels/h-main/messages')
        ..hold('GET /api/channels/h-other/messages');
      await tap('group:h:h-main:m-h');
      await until(() => app.chat?.channelId == 'h-main');
      expect(app.group?.id, 'h');
      await until(() => server.count('GET /api/channels/h-main/messages') == 1);
      server.release('GET /api/channels/h-main/messages');
      await until(() => app.chat!.messages.isNotEmpty);
      expect(server.count('GET /api/groups/h'), 1); // and what's new in the server is on its way
      await until(() => app.chat!.focusId == 'm-h');

      // Another of its channels, in the server on screen.
      await tap('group:h:h-other:m-other');
      await until(() => app.chat?.channelId == 'h-other');
      server
        ..release('GET /api/groups/h')
        ..release('GET /api/channels/h-other/messages');
      await until(() => app.chat!.messages.firstOrNull?.text == 'hello elsewhere');
      expect(server.count('GET /api/groups/h'), 1);
    });

    phone('a known channel that’s gone meanwhile closes again', () async {
      final (app, _) = await start();
      await until(() => !app.starting && server.count('GET /api/groups/h') == 1);
      await settle();
      server.channels['h'] = ['other'];
      server.refused['/api/channels/h-main/messages'] = 404;
      server.hold('GET /api/groups/h');
      await tap('group:h:h-main:m-h');
      await until(() => app.chat?.channelId == 'h-main');
      server.release('GET /api/groups/h');
      await until(() => app.chat == null);
      expect(app.group?.id, 'h');
      expect(app.group?.channels.map((c) => c.id), ['h-other']);
    });

    phone('a tap as the phone comes back asks for the server once', () async {
      final (app, _) = await start();
      await until(() => !app.starting && app.dms.isNotEmpty);
      await settle();
      addTearDown(() => windowActive.value = true);
      windowActive.value = false;
      server.channels['g'] = ['main', 'other', 'new'];
      server.chats['g-new'] = {'id': 'm-new', 'text': 'hello in new'};
      server.asked.clear();
      server.hold('GET /api/groups/g');
      await tap('group:g:g-new:m-new'); // (Android says so before the app is in front)
      windowActive.value = true;
      await until(() => server.count('GET /api/groups/g') > 0 && server.count('GET /api/channels/g-new/messages') > 0);
      await settle();
      expect(app.chat, isNull); // not before the server says it's there for you
      server.release('GET /api/groups/g');
      await until(() => app.chat?.messages.firstOrNull?.text == 'hello in new');
      await settle();
      expect(server.count('GET /api/groups/g'), 1);
      expect(server.count('GET /api/channels/g-new/messages'), 1);
    });

    phone('without a connection it opens once there is one', () async {
      launched = ['group:h:h-main:m-h'];
      server.refused['/api/me'] = 502;
      final (app, opened) = await start();
      await until(() => app.reconnecting);
      await settle();
      expect(opened, isEmpty);
      server.refused.clear();
      app.retryConnection();
      await until(() => app.chat?.messages.firstOrNull?.text == 'hello in h' && !app.starting);
      await settle();
      expect(opened, ['group:h:h-main:m-h']);
    });
  });
}
