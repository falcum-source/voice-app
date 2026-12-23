@TestOn('linux')
library;

import 'dart:io';

import 'package:destinova/app_usage_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('what the memory is made of is read again when it changed, else every 15th reading', () {
    final pace = PartsPace();
    var fresh = true;
    // [readings] at the same memory: how many of them read the parts.
    int read(double? mb, [int readings = 1]) {
      var due = 0;
      for (var i = 0; i < readings; i++) {
        if (pace.due(mb, fresh: fresh)) due++;
        fresh = false;
      }
      return due;
    }

    expect(read(200, 300), 20);
    expect(read(216), 1, reason: 'much more');
    expect(read(204, 5), 0);
    expect(read(199), 1, reason: 'much less');
    expect(read(219.9), 1);
    expect(read(223), 0);
    expect(read(223.9), 1, reason: 'the most so far, by 4 MB');
    expect(read(222, 14), 0);
    expect(read(222), 1);
    expect(read(null, 3), 3);
    expect(read(222), 1);
    expect(read(222), 0);

    // A new recording has nothing yet, whatever the one before it had.
    fresh = true;
    expect(read(150), 1);
    expect(read(150), 0);
    expect(read(154), 1, reason: 'the most in this one');
  });

  test('what the reading itself took is left out of the app’s processor time, once', () {
    final pace = PartsPace();
    expect(pace.without(100), 100);
    pace.cost(80);
    expect(pace.without(100), 20);
    expect(pace.without(100), 100);
    pace.cost(130);
    expect(pace.without(100), 0);
    expect(pace.without(100), 100);
  });

  test('an Android reading takes its own cost off the next processor figure', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    var parts = <String, Object?>{'native-heap': 40.0, 'cpu-ms': 1e9};
    var reads = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('destinova/memory'),
      (_) async {
        reads++;
        return parts;
      },
    );
    int ticks() {
      final stat = File('/proc/self/stat').readAsStringSync();
      return int.parse(stat.substring(stat.lastIndexOf(')') + 2).split(' ')[11]);
    }

    // The app's processor figure after it has worked for a moment.
    Future<double> cpu() async {
      final from = ticks();
      while (ticks() < from + 5) {}
      return (await readAppUsage())!.cpu!;
    }

    await readAppUsage();
    expect(await cpu(), greaterThan(0));
    final first = await androidMemory(fresh: true);
    expect(first!.memoryParts, [('native code (Flutter\'s engine, voice engine, plugins)', 40.0)]);
    expect(await cpu(), 0);
    expect(await cpu(), greaterThan(0));

    // An app from before that said what it cost.
    parts = {'native-heap': 40.0};
    await androidMemory(fresh: true);
    expect(await cpu(), greaterThan(0));
    expect(reads, 2);
  });
}
