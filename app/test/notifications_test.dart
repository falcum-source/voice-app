import 'dart:async';

import 'package:destinova/e2ee.dart' show unreadableText;

import 'dart:ui' show AppLifecycleState;

import 'package:destinova/alerts.dart';
import 'package:destinova/api.dart';
import 'package:destinova/push.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PushApi extends Api {
  _PushApi() : super('https://example.test', token: 'user');
  final calls = <String>[];
  final reply = Completer<bool>();

  @override
  Future<bool> saveAndroidPushToken(String token, String binding) async {
    calls.add('android $token $binding');
    return true;
  }

  @override
  Future<bool> savePushToken(String token, {bool sandbox = false}) {
    calls.add('save $token');
    return reply.future;
  }

  @override
  Future<void> removePushToken(String token) async {
    calls.add('remove $token');
  }
}

const _channel = MethodChannel('destinova/push');
Future<void> _native(WidgetTester tester, String method, String value) async {
  final response = Completer<void>();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall(method, value)),
    (_) => response.complete(),
  );
  await response.future;
}

DmChat _dm(int unread, [String text = 'An example message', String id = 'chat']) => DmChat(
  id: id,
  isGroup: false,
  title: 'Sam',
  name: null,
  ownerId: 'owner',
  isOwner: false,
  members: [],
  channelId: 'channel',
  unread: unread,
  lastText: text,
);

const _local = MethodChannel('dexterous.com/flutter/local_notifications');
const _desktop = MethodChannel('destinova/desktop');

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  tearDown(() {
    _channel.setMethodCallHandler(null);
  });

  testWidgets('Android only hands off local delivery after registration and restores the tap once', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return call.method == 'takeOpened' ? 'group:team:room:m1' : null;
    });
    final api = _PushApi();
    final opened = <String>[];
    final push = Push(api)..onOpen = opened.add;
    await push.set(true);
    expect(push.active, isFalse);
    await _native(tester, 'token', 'device');
    expect(push.active, isTrue);
    final binding = calls.singleWhere((c) => c.method == 'binding').arguments as String;
    expect(binding, hasLength(64));
    expect(api.calls.single, 'android device $binding');
    expect(await push.openedFromNotification(), isTrue);
    await push.ready();
    await push.ready();
    expect(opened, ['group:team:room:m1']);
    await push.set(false);
    expect(push.active, isFalse);
    expect(api.calls.last, 'remove device');
    expect(calls.last.method, 'signedOut');
  }, variant: android);

  testWidgets('a background mention keeps its channel and message in the tap payload', (tester) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final shown = <Map>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_local, (call) async {
      if (call.method == 'show') shown.add(call.arguments as Map);
      return call.method == 'initialize' ? true : null;
    });
    SharedPreferences.setMockInitialValues({});
    final alerts = Alerts(await SharedPreferences.getInstance())..setChoice(AlertKind.mention, sound: false);
    await alerts.start();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    alerts.groupsLoaded([GroupSummary('team', 'Team', false)]);
    alerts.groupsLoaded([GroupSummary('team', 'Team', false, mentions: 1, tags: 1,
      latestFrom: 'sam', latestFromName: 'Sam', latestText: 'x' * 121, latestChannelId: 'private', latestMessageId: 'm1')]);
    await tester.pump();
    expect(shown.single['title'], 'Sam tagged you in Team');
    expect(shown.single['body'], '${'x' * 120}…');
    expect(shown.single['payload'], 'group:team:private:m1');
    alerts.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }, variant: android);

  testWidgets('Android still alerts after a failed Mark unread and clears the encrypted DM on read', (tester) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final shown = <Map>[];
    final cancelled = <int>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_local, (call) async {
      if (call.method == 'show') shown.add(call.arguments as Map);
      if (call.method == 'cancel') cancelled.add((call.arguments as Map)['id'] as int);
      return call.method == 'getNotificationAppLaunchDetails' ? null : true;
    });
    SharedPreferences.setMockInitialValues({});
    final alerts = Alerts(await SharedPreferences.getInstance())..setChoice(AlertKind.dm, sound: false);
    await alerts.start();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    alerts.dmsLoaded([_dm(0)]);
    await expectLater(alerts.markUnread(_dm(0), () async => throw ApiException(503, 'offline')),
        throwsA(isA<ApiException>()));
    alerts.dmsLoaded([_dm(1, unreadableText)]);
    await tester.pump();
    expect(shown.single['title'], 'Sam');
    expect(shown.single['body'], 'New message');
    expect(shown.single['payload'], 'dm:chat');
    alerts.dmsLoaded([_dm(1, 'Now decrypted')]);
    await tester.pump();
    expect(shown, hasLength(1));
    alerts.dmsLoaded([_dm(0)]);
    await tester.pump();
    expect(cancelled, [shown.single['id']]);
    alerts.dmsLoaded([_dm(1, 'A **new** message')]);
    await tester.pump();
    expect(shown.last['body'], 'A new message');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    alerts.clear();
  }, variant: android);

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    final isAndroid = platform == TargetPlatform.android;
    testWidgets('background DM and mention previews on $platform', (tester) async {
      if (isAndroid) {
        AndroidFlutterLocalNotificationsPlugin.registerWith();
      } else {
        IOSFlutterLocalNotificationsPlugin.registerWith();
      }
      final shown = <Map>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_local, (call) async {
        if (call.method == 'show') shown.add(call.arguments as Map);
        return call.method == 'initialize' ? true : null;
      });
      SharedPreferences.setMockInitialValues({});
      final alerts = Alerts(await SharedPreferences.getInstance())
        ..setChoice(AlertKind.dm, sound:false)
        ..setChoice(AlertKind.mention, sound:false);
      await alerts.start();
      alerts.dmsLoaded([_dm(0)]);
      alerts.groupsLoaded([GroupSummary('team', 'Gaming', false)]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      alerts.dmsLoaded([_dm(1, '🌙' * 121)]);
      await tester.pump();
      expect(shown.single['title'], 'Sam');
      expect(shown.single['body'], '${'🌙' * 120}…');
      alerts.groupsLoaded([GroupSummary('team','Gaming',false,mentions:1,tags:1,
        latestFrom:'alex',latestFromName:'Alex',latestText:'Meet at eight')]);
      await tester.pump();
      expect(shown.last['title'], 'Alex tagged you in Gaming');
      expect(shown.last['body'], 'Meet at eight');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      alerts.clear();
    },variant:TargetPlatformVariant.only(platform));

    testWidgets('a cold launch keeps only unread local alerts and reserves their tap IDs', (tester) async {
      if (isAndroid) {
        AndroidFlutterLocalNotificationsPlugin.registerWith();
      } else {
        IOSFlutterLocalNotificationsPlugin.registerWith();
      }
      final shown = <Map>[];
      final cancelled = <int, String?>{};
      final delivered = <Map>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_local, (call) async {
        switch (call.method) {
          case 'show':
            shown.add(call.arguments as Map);
          case 'getActiveNotifications':
            return delivered;
          case 'cancel':
            final args = call.arguments;
            if (args is Map) {
              cancelled[args['id'] as int] = args['tag'] as String?;
            } else {
              cancelled[args as int] = null;
            }
        }
        return call.method == 'initialize' ? true : null;
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final first = Alerts(prefs)..setChoice(AlertKind.dm, sound: false);
      await first.start();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      first.dmsLoaded([]);
      first.dmsLoaded([_dm(1), _dm(1, 'Another', 'other'), _dm(1, 'Gone', 'removed')]);
      first.dmsLoaded([_dm(2), _dm(1, 'Another', 'other'), _dm(1, 'Gone', 'removed')]);
      await tester.pump();
      expect(shown, hasLength(4));
      for (final message in shown) {
        final details = message['platformSpecifics'] as Map;
        final tag = details[isAndroid ? 'tag' : 'threadIdentifier'] as String?;
        expect(tag, isNotNull);
        if (isAndroid) expect(tag, isNot(contains('chat')));
        expect(tag, isNot(contains('Another')));
        delivered.add({
          'id': message['id'],
          if (isAndroid) ...{'tag': tag, 'channelId': 'messages'} else 'groupKey': tag,
        });
      }
      // A foreground service, a system-made group or an Apple push is managed separately.
      if (isAndroid) {
        delivered.addAll([
          {'id': 4242, 'channelId': 'screen'},
          {'id': 2147483647, 'tag': 'ranker_group', 'channelId': 'messages'},
        ]);
      } else {
        delivered.add({'groupKey': 'dm:chat'});
      }
      final reopened = Alerts(prefs);
      await reopened.start();
      expect(cancelled, isEmpty);
      reopened.dmsLoaded([_dm(2), _dm(1, 'Another', 'other')]);
      reopened.readDm('chat');
      await tester.pump();
      expect(cancelled.keys, unorderedEquals([shown[0]['id'], shown[2]['id'], shown[3]['id']]));
      for (final id in cancelled.keys) {
        expect(cancelled[id], delivered.singleWhere((a) => a['id'] == id)['tag']);
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      reopened.dmsLoaded([_dm(2, 'Another', 'other')]);
      await tester.pump();
      expect(shown, hasLength(5));
      expect(shown.last['id'], greaterThan(shown[3]['id'] as int));
      reopened.clear();
      await tester.pump();
      expect(cancelled.keys, unorderedEquals(shown.map((m) => m['id'])));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('reading or signing out during Android startup removes old messages only', (tester) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final pending = Completer<List<Map>>();
    final cancelled = <int>[];
    Map? message;
    var restoring = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_local, (call) async {
      if (call.method == 'getActiveNotifications') return restoring ? pending.future : <Map>[];
      if (call.method == 'show') message = call.arguments as Map;
      if (call.method == 'cancel') cancelled.add((call.arguments as Map)['id'] as int);
      return call.method == 'initialize' ? true : null;
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final first = Alerts(prefs)..setChoice(AlertKind.dm, sound: false);
    await first.start();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    first.dmsLoaded([]);
    first.dmsLoaded([_dm(1)]);
    await tester.pump();
    final tag = message!['platformSpecifics']['tag'];
    restoring = true;
    final reading = Alerts(prefs);
    final signingOut = Alerts(prefs);
    final loading = Future.wait([reading.start(), signingOut.start()]);
    await tester.pump();
    reading.dmsLoaded([_dm(1)]);
    reading.readDm('chat');
    signingOut.clear();
    pending.complete([
      {'id': 17, 'tag': tag, 'channelId': 'messages'},
      {'id': 4242, 'channelId': 'screen'},
    ]);
    await loading;
    await tester.pump();
    expect(cancelled, [17, 17]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }, variant: android);

  testWidgets('an older Android alert waits until DMs and server notifications are all read', (tester) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final cancelled = <int>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_local, (call) async {
      if (call.method == 'getActiveNotifications') {
        return [
          {'id': 42, 'channelId': 'messages'},
          {'id': 43, 'channelId': 'calls'},
          {'id': 44, 'channelId': 'voice'},
          {'id': 45, 'channelId': 'messages', 'tag': 'unrelated'},
        ];
      }
      if (call.method == 'cancel') {
        expect((call.arguments as Map)['tag'], isNull);
        cancelled.add((call.arguments as Map)['id'] as int);
      }
      return call.method == 'initialize' ? true : null;
    });
    SharedPreferences.setMockInitialValues({});
    final alerts = Alerts(await SharedPreferences.getInstance());
    await alerts.start();
    expect(await alerts.openedFromNotification(), isFalse);
    alerts.dmsLoaded([_dm(0)]);
    alerts.groupsLoaded([GroupSummary('a', 'Group', false, mentions: 1, updates: 1)]);
    await tester.pump();
    expect(cancelled, [43]);
    alerts.groupsLoaded([GroupSummary('a', 'Group', false, updates: 1)]);
    await tester.pump();
    expect(cancelled, [43]);
    alerts.groupsLoaded([]);
    await tester.pump();
    expect(cancelled, [43, 42]);
  }, variant: android);

  testWidgets('an Android launch response arriving after sign-out cannot open an old chat', (tester) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final starting = Completer<Map>();
    final opened = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_local, (call) async {
      if (call.method == 'getNotificationAppLaunchDetails') return starting.future;
      return call.method == 'initialize' ? true : null;
    });
    SharedPreferences.setMockInitialValues({});
    final alerts = Alerts(await SharedPreferences.getInstance())..onOpen = opened.add;
    final start = alerts.start();
    await tester.pump();
    alerts.clear();
    starting.complete({
      'notificationLaunchedApp': true,
      'notificationResponse': {'notificationResponseType': 0, 'notificationId': 7, 'payload': 'dm:team'},
    });
    await start;
    expect(opened, isEmpty);
    expect(await alerts.openedFromNotification(), isFalse);
  }, variant: android);

  for (final action in ['read', 'sign out', 'remove chat', 'turn off notifications']) {
    testWidgets('a late Android alert is cancelled on $action', (tester) async {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      final initializing = Completer<bool>();
      final shown = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_local, (call) async {
        if (call.method == 'initialize') return initializing.future;
        if (call.method == 'show') shown.add(call.arguments);
        return null;
      });
      SharedPreferences.setMockInitialValues({});
      final alerts = Alerts(await SharedPreferences.getInstance())..setChoice(AlertKind.dm, sound: false);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      alerts.dmsLoaded([_dm(0)]);
      alerts.dmsLoaded([_dm(1)]);
      await tester.pump();
      switch (action) {
        case 'read':
          alerts.dmsLoaded([_dm(0)]);
        case 'remove chat':
          alerts.dmsLoaded([]);
        case 'sign out':
          alerts.clear();
        case 'turn off notifications':
          await alerts.setNotifications(false);
      }
      initializing.complete(true);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      alerts.clear();
      expect(shown, isEmpty);
    }, variant: android);
  }

  testWidgets('sign out hides existing Windows banners and cancels any still being prepared', (tester) async {
    final focused = Completer<bool>();
    final shown = <Object?>[];
    final hidden = <Object?>[];
    var busy = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_desktop, (call) async {
      if (call.method == 'focused') return busy ? focused.future : false;
      if (call.method == 'bannerShow') shown.add(call.arguments);
      if (call.method == 'bannerHide') hidden.add((call.arguments as Map)['about']);
      return null;
    });
    SharedPreferences.setMockInitialValues({});
    final alerts = Alerts(await SharedPreferences.getInstance())..setChoice(AlertKind.dm, sound: false);
    alerts.dmsLoaded([_dm(0)]);
    alerts.dmsLoaded([_dm(1)]);
    await tester.pump();
    expect(shown, hasLength(1));
    hidden.clear();
    busy = true;
    alerts.dmsLoaded([_dm(2)]);
    await tester.pump();
    alerts.clear();
    focused.complete(false);
    await tester.pump();
    expect(hidden, contains('dm:chat'));
    expect(shown, hasLength(1));
  }, variant: windows);

  testWidgets('on Android a notification launching a closed app is handled exactly once', (tester) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (call) async {
      if (call.method == 'getNotificationAppLaunchDetails') {
        return {
          'notificationLaunchedApp': true,
          'notificationResponse': {'notificationResponseType': 0, 'notificationId': 7, 'payload': 'dm:team'},
        };
      }
      return true;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async => {17: 1},
    );
    SharedPreferences.setMockInitialValues({});
    final opened = <String>[];
    final alerts = Alerts(await SharedPreferences.getInstance())..onOpen = opened.add;
    final starting = Future.wait([alerts.start(), alerts.start()]);
    expect(await alerts.openedFromNotification(), isTrue);
    await starting;
    expect(opened, ['dm:team']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android requests once after sign-in and reflects later changes in phone settings', (tester) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger = tester.binding.defaultBinaryMessenger;
    var requests = 0;
    var granted = false;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async => call.method == 'getNotificationAppLaunchDetails' ? null : true,
    );
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      if (call.method == 'requestPermissions') {
        requests++;
        return {17: granted ? 1 : 0};
      }
      return granted ? 1 : 0;
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final alerts = Alerts(prefs);
    await alerts.start();
    expect(requests, 0);
    await alerts.checkPhonePermission(askOnce: true);
    expect(alerts.notificationsOn, isFalse);
    expect(requests, 1);
    final reopened = Alerts(prefs);
    await reopened.checkPhonePermission(askOnce: true);
    expect(requests, 1);
    expect(reopened.notificationsOn, isFalse);
    granted = true;
    await reopened.checkPhonePermission();
    expect(reopened.notificationsOn, isTrue);
    await reopened.setNotifications(false);
    await reopened.checkPhonePermission();
    expect(reopened.notificationsOn, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('iOS only requests permission after sign-in and respects a later switch off', (tester) async {
    IOSFlutterLocalNotificationsPlugin.registerWith();
    final messenger = tester.binding.defaultBinaryMessenger;
    final permission = Completer<bool>();
    var requests = 0;
    messenger.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (call) async {
      switch (call.method) {
        case 'initialize':
          final settings = call.arguments as Map;
          expect(settings['requestAlertPermission'], isFalse);
          expect(settings['requestBadgePermission'], isFalse);
          expect(settings['requestSoundPermission'], isFalse);
          return true;
        case 'requestPermissions':
          requests++;
          return permission.future;
        case 'checkPermissions':
          return {'isEnabled': true};
      }
      return null;
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final changes = <bool>[];
    final alerts = Alerts(prefs)..onNotificationsChanged = changes.add;
    await alerts.start();
    expect(requests, 0);
    final on = alerts.setNotifications(true);
    await tester.pump();
    expect(requests, 1);
    await alerts.setNotifications(false);
    permission.complete(true);
    await on;
    expect(changes, [false]);
    expect(alerts.notificationsOn, isFalse);
    expect(prefs.getBool('alerts.notifications'), isFalse);
  }, variant: ios);

  testWidgets('turning off iOS notifications during registration leaves them off', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async => null);
    final api = _PushApi();
    final push = Push(api);
    await push.set(true);
    final pending = _native(tester, 'token', 'device');
    await tester.pump();
    expect(api.calls, ['save device']);
    final off = push.set(false);
    await tester.pump();
    api.reply.complete(true);
    await Future.wait([pending, off]);
    expect(push.active, isFalse);
    expect(api.calls, ['save device', 'remove device']);
  }, variant: ios);

  testWidgets('a late registration or tap from the old account is forgotten on sign out', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async => null);
    final api = _PushApi();
    final opened = <String>[];
    final push = Push(api)..onOpen = opened.add;
    await push.set(true);
    await _native(tester, 'opened', 'dm:old');
    final pending = _native(tester, 'token', 'device');
    await tester.pump();
    push.signedOut();
    api.token = 'new user';
    api.reply.complete(true);
    await pending;
    await push.ready();
    expect(push.active, isFalse);
    expect(opened, isEmpty);
  }, variant: ios);

  testWidgets('starting signed in preserves the iOS preview key until checked and sign out clears alerts', (
    tester,
  ) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return null;
    });
    final api = _PushApi();
    final push = Push(api);
    await tester.pump();
    expect(calls, isEmpty);
    push.signedOut();
    api.token = null;
    await tester.pump();
    // The extension shares secure storage now. No private key crosses the push channel.
    expect(calls, ['signedOut']);
  }, variant: ios);

  testWidgets('the newest iOS notification wins during launch', (tester) async {
    final launching = Completer<String>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'takeOpened') return launching.future;
      return null;
    });
    final opened = <String>[];
    final push = Push(_PushApi())..onOpen = opened.add;
    final launch = push.ready();
    await tester.pump();
    await _native(tester, 'opened', 'group:new');
    launching.complete('dm:earlier');
    await launch;
    expect(opened, ['group:new']);
  }, variant: ios);
}
