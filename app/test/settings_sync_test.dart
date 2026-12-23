import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:destinova/alerts.dart';
import 'package:destinova/ui/theme.dart' show Appearance;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:destinova/api.dart';
import 'package:destinova/settings_sync.dart';

/// The settings on the account, as the server keeps them; `mark` changes at each save that changes them.
class Account {
  Map<String, dynamic> settings = {};
  int mark = 0;
  int saves = 0;
}

class FakeApi extends Api {
  FakeApi(this.account) : super('http://test', token: 't');
  final Account account;
  bool offline = false;
  Map<String, dynamic>? lastSent;
  int asked = 0;

  @override
  Future<(ProfileLook, Map<String, dynamic>)> myProfileAndSettings() async {
    asked++;
    if (offline) throw ApiException(0, 'offline');
    return (ProfileLook.fromJson(const {}), jsonDecode(jsonEncode(account.settings)) as Map<String, dynamic>);
  }

  @override
  Future<void> saveSettings(Map<String, dynamic> settings, {Set<String>? changed}) async {
    if (offline) throw ApiException(0, 'offline');
    lastSent = settings;
    if (changed != null) settings = {...account.settings, for (final k in changed) k: settings[k]};
    final json = jsonEncode(settings);
    if (json != jsonEncode(account.settings)) account.mark++;
    account.settings = jsonDecode(json) as Map<String, dynamic>;
    account.saves++;
  }
}

/// One of your devices: its own copy of what follows the account.
class Device {
  /// [before]: the same device before the app was closed and opened again.
  Device(Account account, [Device? before]) : api = FakeApi(account) {
    if (before != null) {
      servers = before.servers;
      pins = before.pins;
      disk = before.disk;
      before.api.offline = true;
    }
    sync =
        SettingsSync.bare(
            api,
            notifications: () => const {'muted': <String>[]},
            applyNotifications: (_) {},
          )
          ..kept = (() => disk)
          ..keep = ((text) => disk = text)
          ..serverFolders = (() => servers)
          ..applyServerFolders = ((json) => servers = [...(json as List).cast<Object>()])
          ..hiddenStreaks = (() => hidden)
          ..applyHiddenStreaks = ((ids) => hidden = ids)
          ..pinnedDms = (() => pins)
          ..applyPinnedDms = ((ids) => pins = ids);
  }

  final FakeApi api;
  late final SettingsSync sync;
  List<Object> servers = [];
  List<String> hidden = [];
  List<String> pins = [];
  String? disk;

  void move(List<Object> order) {
    servers = order;
    sync.serverFoldersChanged();
  }

  void seen() => sync.seen('${api.account.mark}');
}

void main() {
  const second = Duration(seconds: 1);

  test('two devices fetching the same snapshot update separate sections', () {
    fakeAsync((async) {
      final account = Account();
      final first = Device(account), secondDevice = Device(account);
      first.sync.start();
      secondDevice.sync.start();
      async.flushMicrotasks();
      first.hidden = ['hidden'];
      first.sync.hiddenStreaksChanged();
      secondDevice.pins = ['pinned'];
      secondDevice.sync.pinnedDmsChanged();
      async.elapse(second);
      expect(account.settings['hiddenStreaks'], ['hidden']);
      expect(account.settings['pinnedDms'], ['pinned']);
    });
  });

  test('a setting changed on a device left open doesn\'t put its older server order back', () {
    fakeAsync((async) {
      final account = Account();
      final pc = Device(account), phone = Device(account);
      pc.sync.start();
      phone.sync.start();
      async.flushMicrotasks();

      pc.move(['b', 'a']);
      async.elapse(second);
      expect(account.settings['serverFolders'], ['b', 'a']);

      // The phone hasn't heard of it yet, and pins a chat.
      phone.pins = ['dm'];
      phone.sync.pinnedDmsChanged();
      async.elapse(second);
      expect(account.settings['serverFolders'], ['b', 'a']);
      expect(account.settings['pinnedDms'], ['dm']);
      expect(phone.servers, ['b', 'a']);
    });
  });

  test('an open device takes on what another one saved, when the server says so', () {
    fakeAsync((async) {
      final account = Account();
      final pc = Device(account), phone = Device(account);
      pc.sync.start();
      phone.sync.start();
      async.flushMicrotasks();
      pc.seen();
      phone.seen();

      pc.move([
        'b',
        {
          'id': 'f1',
          'servers': ['a', 'c'],
        },
      ]);
      async.elapse(second);
      final saves = account.saves;
      phone.seen();
      pc.seen();
      async.flushMicrotasks();
      expect(phone.servers, pc.servers);
      expect(account.saves, saves, reason: 'taking them on saves nothing');

      phone.pins = ['dm1'];
      phone.sync.pinnedDmsChanged();
      async.elapse(second);
      pc.seen();
      async.flushMicrotasks();
      expect(pc.pins, ['dm1']);

      phone.hidden = ['dm2'];
      phone.sync.hiddenStreaksChanged();
      async.elapse(second);
      pc.seen();
      async.flushMicrotasks();
      expect(pc.hidden, ['dm2']);
      pc.hidden = [];
      pc.sync.hiddenStreaksChanged();
      async.elapse(second);
      phone.seen();
      async.flushMicrotasks();
      expect(phone.hidden, isEmpty);
      expect(phone.pins, ['dm1']);
      expect(pc.servers, phone.servers);
    });
  });

  test('what was just changed here isn\'t undone by what arrives', () {
    fakeAsync((async) {
      final account = Account();
      final pc = Device(account), phone = Device(account);
      pc.sync.start();
      phone.sync.start();
      async.flushMicrotasks();
      pc.seen();
      phone.seen();

      pc.pins = ['dm'];
      pc.sync.pinnedDmsChanged();
      async.elapse(second);
      phone.move(['c', 'b', 'a']); // not saved yet
      phone.seen();
      async.flushMicrotasks();
      expect(phone.servers, ['c', 'b', 'a']);
      expect(phone.pins, ['dm']);
      async.elapse(second);
      expect(account.settings['serverFolders'], ['c', 'b', 'a']);
      expect(account.settings['pinnedDms'], ['dm']);
    });
  });

  test('a change made offline is saved once the server answers again', () {
    fakeAsync((async) {
      final account = Account();
      final pc = Device(account);
      pc.sync.start();
      async.flushMicrotasks();
      pc.api.offline = true;
      pc.move(['b', 'a']);
      async.elapse(second);
      expect(account.settings['serverFolders'], isNull);
      pc.api.offline = false;
      async.elapse(const Duration(seconds: 20));
      expect(account.settings['serverFolders'], ['b', 'a']);
    });
  });

  test('a change made offline, or right before the app closed, survives until the next start', () {
    fakeAsync((async) {
      final account = Account()
        ..settings = {
          'serverFolders': ['a', 'b'],
          'pinnedDms': ['old'],
        };
      final pc = Device(account);
      pc.sync.start();
      async.flushMicrotasks();
      pc.move(['b', 'a']); // closed before the second is over
      var opened = Device(account, pc);
      opened.sync.start();
      async.flushMicrotasks();
      expect(opened.servers, ['b', 'a']);
      expect(account.settings['serverFolders'], ['b', 'a']);
      expect(opened.pins, ['old']);

      // Opened and closed offline: the next start finds the network again.
      opened = Device(account, opened)..api.offline = true;
      opened.sync.start();
      async.flushMicrotasks();
      opened.pins = ['old', 'new'];
      opened.sync.pinnedDmsChanged();
      async.elapse(const Duration(seconds: 30));
      final saves = account.saves;
      opened = Device(account, opened);
      opened.sync.start();
      async.flushMicrotasks();
      expect(opened.pins, ['old', 'new']);
      expect(account.settings['pinnedDms'], ['old', 'new']);
      expect(account.saves, saves + 1);

      // Nothing left to save after that.
      opened = Device(account, opened);
      opened.sync.start();
      async.flushMicrotasks();
      expect(account.saves, saves + 1);
    });
  });

  test('a change kept from an earlier start doesn\'t undo what another device chose since', () {
    fakeAsync((async) {
      final account = Account()..settings = {'serverFolders': ['a', 'b', 'c']};
      final phone = Device(account), pc = Device(account);
      phone.sync.start();
      pc.sync.start();
      async.flushMicrotasks();
      phone.api.offline = true;
      phone.move(['b', 'a', 'c']);
      async.elapse(second);
      pc.move(['c', 'b', 'a']);
      async.elapse(second);
      final opened = Device(account, phone);
      opened.sync.start();
      async.flushMicrotasks();
      expect(opened.servers, ['c', 'b', 'a']);
      expect(account.settings['serverFolders'], ['c', 'b', 'a']);
      phone.sync.stop();
      expect(phone.disk, isNull, reason: 'signed out: the next account has its own');
    });
  });

  test('what came with the check of who you are is taken without asking again, that once', () {
    fakeAsync((async) {
      final account = Account()
        ..settings = {
          'pinnedDms': ['a'],
          'appearance': {'theme': 'old'},
        };
      final pc = Device(account);
      final came = (const ProfileLook(bio: 'Hi'), jsonDecode(jsonEncode(account.settings)) as Map<String, dynamic>);
      final bios = <String>[];
      pc.sync.onProfile = (profile) => bios.add(profile.bio);
      // Changed here while the answer was on its way: kept, and saved.
      pc.move(['x']);
      pc.sync.start(came);
      async.flushMicrotasks();
      expect(bios, ['Hi']);
      expect(pc.pins, ['a']);
      expect(pc.servers, ['x']);
      expect(pc.api.asked, 0);
      expect(account.settings['serverFolders'], ['x']);
      expect(pc.api.lastSent, isNot(contains('appearance')));
      expect(came.$2, contains('appearance')); // handed over, not changed
      // Another device saves: asked for now, not the same answer again.
      pc.seen();
      account.settings = {...account.settings, 'pinnedDms': ['b']};
      account.mark++;
      pc.seen();
      async.flushMicrotasks();
      expect(pc.api.asked, 1);
      expect(pc.pins, ['b']);
      expect(pc.servers, ['x']);
    });
  });

  test('an answer that came with a sign-in that has ended is not taken', () {
    fakeAsync((async) {
      final pc = Device(Account());
      pc.sync.start((const ProfileLook(), {'pinnedDms': ['a']}));
      pc.sync.stop();
      async.elapse(const Duration(minutes: 1));
      expect(pc.pins, isEmpty);
      expect(pc.api.asked, 0);
    });
  });

  testWidgets('appearance stays local through account updates, sign-out and reload', (tester) async {
    const local = Color(0xff123456);
    SharedPreferences.setMockInitialValues({'appearance.accent': local.toARGB32()});
    final look = Appearance.instance;
    await look.load();
    final account = Account()..settings['appearance'] = {'accent': 9};
    final api = FakeApi(account);
    final sync = SettingsSync(api, Alerts(await SharedPreferences.getInstance()));
    await sync.start();
    expect(look.accentColor, local);
    expect(api.lastSent, isNotNull);
    expect(api.lastSent!.containsKey('appearance'), isFalse);
    sync.seen('1');
    account.settings['appearance'] = {'accent': 10};
    sync.seen('2');
    await tester.pump();
    expect(look.accentColor, local);

    final saves = account.saves;
    const updated = Color(0xffabcdef);
    look.setAccent(updated);
    await tester.pump(second);
    expect(account.saves, saves);
    sync.stop();
    expect(look.accentColor, updated);
    await look.load();
    expect(look.accentColor, updated);
  });

  test('a new account gets no appearance and keeps changes made before settings arrive', () {
    fakeAsync((async) {
      final account = Account();
      final pc = Device(account);
      pc.sync.start();
      async.flushMicrotasks();
      expect(account.settings.containsKey('appearance'), isFalse);
      expect(account.settings.containsKey('serverFolders'), false);

      account.settings = {
        ...account.settings,
        'serverFolders': ['a', 'b'],
      };
      final phone = Device(account);
      phone.sync.start();
      phone.move(['b', 'a']); // before the account's settings arrived
      async.flushMicrotasks();
      expect(account.settings['serverFolders'], ['b', 'a']);
    });
  });
}
