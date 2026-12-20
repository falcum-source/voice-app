import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/device_heat.dart';
import 'package:destinova/media_budget.dart';
import 'package:destinova/memory_trim.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/state.dart';
import 'package:destinova/visible_timer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Directories extends Api {
  _Directories() : super('https://memory.invalid', token: 'test');
  final calls = <String>[];
  static const sizes = {'a': 1000, 'b': 2200, 'c': 4000, 'd': 3000};

  @override
  Future<(List<GroupSummary>, String)> groups() async =>
      ([for (final id in sizes.keys) GroupSummary(id, id, false)], 'groups');

  @override
  Future<(Group, String, String)> groupWhenChanged(String id, String mark) async {
    calls.add(id);
    return (
      Group(
        id: id,
        name: id,
        isOwner: false,
        inviteCode: '',
        rooms: [],
        members: [for (var i = 0; i < sizes[id]!; i++) User('$id$i', 'person$i')],
      ),
      'mark',
      id,
    );
  }
}

void main() {
  testWidgets('large member lists limit prefetch without dropping the open server or the call', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Directories();
    final previous = Avatars.instance.api;
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    try {
      await state.refreshGroups();
      // AppState also schedules the initial headphone check at 700 ms.
      await tester.pump(const Duration(seconds: 1));
      expect(api.calls, ['a', 'b']);
      final current = await state.groupFor('a');
      final call = await state.groupFor('b');
      state.group = current;
      state.voice.groupId = call.id;
      expect((await state.groupFor('c')).members, hasLength(4000));
      expect((await state.groupFor('d')).members, hasLength(3000));
      state.group = null;
      expect(await state.groupFor('a'), same(current));
      expect(await state.groupFor('b'), same(call));
      expect(api.calls, ['a', 'b', 'c', 'd']);
      expect((await state.groupFor('c')).members, hasLength(4000));
      expect(api.calls.last, 'c');
    } finally {
      state.dispose();
      Avatars.instance.api = previous;
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('adjacent timers share one clock and unsubscribe cleanly', (
    tester,
  ) async {
    final active = ValueNotifier(true);
    var a = 0;
    var b = 0;
    final first = VisibleTimer(active, const Duration(seconds: 1), () => a++);
    final second = VisibleTimer(active, const Duration(seconds: 1), () => b++);
    expect(VisibleTimer.activeClocks, 1);
    await tester.pump(const Duration(seconds: 2));
    expect((a, b), (2, 2));
    first.dispose();
    first.shown = false;
    first.shown = true;
    expect(first.running, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect((a, b), (2, 4));
    active.value = false;
    expect(VisibleTimer.activeClocks, 0);
    active.value = true;
    second.dispose();
    active.dispose();
    expect(VisibleTimer.activeClocks, 0);
  });

  testWidgets(
    'mobile budgets shrink after sustained backgrounding and recover after pressure',
    (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final old = cache.maximumSizeBytes;
      final count = cache.maximumSize;
      final pictures = Pictures.instance;
      MemoryTrim.start();
      addTearDown(() {
        DeviceHeat.state.value = 0;
        pictures.forget();
        cache.maximumSizeBytes = old;
        cache.maximumSize = count;
      });
      void checkBudgets({required bool constrained}) {
        expect(cache.maximumSizeBytes, constrained ? 2000000 : 4000000);
        expect(retainedMedia.limit, constrained ? 2000000 : 6000000);
      }

      checkBudgets(constrained: false);
      final before = MemoryTrim.trimRequests.value;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 19));
      expect(MemoryTrim.trimRequests.value, before);
      await tester.pump(const Duration(seconds: 1));
      expect(MemoryTrim.trimRequests.value, before + 1);
      checkBudgets(constrained: true);
      pictures.put('late', Uint8List(5 << 20));
      expect(pictures.keptBytes, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      checkBudgets(constrained: false);
      tester.binding.handleMemoryPressure();
      checkBudgets(constrained: true);
      DeviceHeat.state.value = 2;
      await tester.pump(const Duration(minutes: 1));
      checkBudgets(constrained: true);
      DeviceHeat.state.value = 0;
      checkBudgets(constrained: false);
      expect(MemoryTrim.constrained, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
