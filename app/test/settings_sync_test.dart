import 'dart:convert';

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

  @override
  Future<(ProfileLook, Map<String, dynamic>)> myProfileAndSettings() async {
    if (offline) throw ApiException(0, 'offline');
    return (ProfileLook.fromJson(const {}), jsonDecode(jsonEncode(account.settings)) as Map<String, dynamic>);
  }

  @override
  Future<void> saveSettings(Map<String, dynamic> settings, {Set<String>? changed}) async {
    if (offline) throw ApiException(0, 'offline');
    if (changed != null) settings = {...account.settings, for (final k in changed) k: settings[k]};
    final json = jsonEncode(settings);
    if (json != jsonEncode(account.settings)) account.mark++;
    account.settings = jsonDecode(json) as Map<String, dynamic>;
    account.saves++;
  }
}

/// One of your devices: its own copy of what follows the account.
class Device {
  Device(Account account) : api = FakeApi(account) {
    sync =
        SettingsSync.bare(
            api,
            look: () => look,
            applyLook: (json) => look = {...json},
            notifications: () => const {'muted': <String>[]},
            applyNotifications: (_) {},
          )
          ..serverFolders = (() => servers)
          ..applyServerFolders = ((json) => servers = [...(json as List).cast<Object>()])
          ..hiddenStreaks = (() => hidden)
          ..applyHiddenStreaks = ((ids) => hidden = ids)
          ..pinnedDms = (() => pins)
          ..applyPinnedDms = ((ids) => pins = ids);
  }

  final FakeApi api;
  late final SettingsSync sync;
  Map<String, dynamic> look = {'accent': 1};
  List<Object> servers = [];
  List<String> hidden = [];
  List<String> pins = [];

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

      // The phone hasn't heard of it yet, and changes its accent colour.
      phone.look = {'accent': 2};
      phone.sync.lookChanged();
      async.elapse(second);
      expect(account.settings['serverFolders'], ['b', 'a']);
      expect(account.settings['appearance'], {'accent': 2});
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

      pc.look = {'accent': 5};
      pc.sync.lookChanged();
      async.elapse(second);
      phone.move(['c', 'b', 'a']); // not saved yet
      phone.seen();
      async.flushMicrotasks();
      expect(phone.servers, ['c', 'b', 'a']);
      expect(phone.look, {'accent': 5});
      async.elapse(second);
      expect(account.settings['serverFolders'], ['c', 'b', 'a']);
      expect(account.settings['appearance'], {'accent': 5});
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

  test('a new account gets this device\'s look; one changed before the account\'s arrive is kept', () {
    fakeAsync((async) {
      final account = Account();
      final pc = Device(account);
      pc.sync.start();
      async.flushMicrotasks();
      expect(account.settings['appearance'], {'accent': 1});
      expect(account.settings.containsKey('serverFolders'), false);

      account.settings = {
        ...account.settings,
        'serverFolders': ['a', 'b'],
        'appearance': {'accent': 9, 'other': true},
      };
      final phone = Device(account);
      phone.sync.start();
      phone.move(['b', 'a']); // before the account's settings arrived
      async.flushMicrotasks();
      expect(account.settings['serverFolders'], ['b', 'a']);
      expect(phone.look, {'accent': 9, 'other': true});
    });
  });
}
