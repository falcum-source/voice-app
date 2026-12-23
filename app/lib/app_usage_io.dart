// The apps' own use (see app_usage.dart): Windows from its counters, Android from /proc.
import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'airplay_stats.dart';
import 'app_usage.dart';
import 'desktop.dart';
import 'device_heat.dart';
import 'pictures.dart';

double? _number(Object? value) => value is num && value >= 0 ? value.toDouble() : null;

String? usageProblem;

Future<AppUsage?> readAppUsage({bool recording = false}) async {
  if (Platform.isWindows) {
    Map<Object?, Object?>? got;
    try {
      final receiver = AirPlayStats.active;
      got = await Desktop.usage(receiverPid: receiver?.pid);
      if (receiver != null && got != null) {
        receiver.sample('CPU % of PC', _number(got['receiverCpu']));
        receiver.sample('private RAM MB', _number(got['receiverRam']));
        receiver.sample('commit MB', _number(got['receiverCommit']));
        receiver.sample('GPU decode %', _number(got['receiverDecode']));
        receiver.sample('GPU 3D %', _number(got['receiverRender']));
      }
    } catch (e) {
      usageProblem = 'Windows gave no reading: $e';
      return null;
    }
    if (got == null) {
      usageProblem = 'Windows gave no reading';
      return null;
    }
    if (got['ready'] != true) {
      usageProblem = 'Windows\'s reading wasn\'t ready';
      return null;
    }
    usageProblem = null;
    return AppUsage(
      cpu: _number(got['cpu']),
      systemCpu: _number(got['systemCpu']),
      cores: (got['cores'] as num?)?.toInt() ?? Platform.numberOfProcessors,
      memoryMb: _number(got['memoryMb']),
      privateRamMb: _number(got['privateRamMb']),
      gpuMemoryMb: _number(got['gpuMemoryMb']),
      gpu: [
        for (final e in (got['gpu'] as List<Object?>?) ?? const [])
          if (e is Map)
            GpuUse(e['adapter'] as String? ?? '', e['engine'] as String? ?? '', _number(e['percent']) ?? 0),
      ],
    );
  }
  if (Platform.isAndroid || Platform.isLinux) return _fromProc();
  if (Platform.isIOS) return _fromIos(recording);
  return null;
}

Future<UsageDetail?> readUsageDetail({bool fresh = false}) async {
  if (Platform.isIOS) return _mobileMemory();
  if (Platform.isAndroid) return androidMemory(fresh: fresh);
  if (!Platform.isWindows) return null;
  final got = await Desktop.usageDetail();
  if (got == null) return null;
  return UsageDetail(
    threads: [
      for (final e in (got['threads'] as List<Object?>?) ?? const [])
        if (e is Map) (name: e['name'] as String? ?? '?', percent: _number(e['percent']) ?? 0),
    ],
    threadCount: (got['threadCount'] as num?)?.toInt() ?? 0,
    workingSetMb: _number(got['workingSetMb']),
    privateMb: _number(got['privateMb']),
    heapsMb: _number(got['heapsMb']),
    heapsUsedMb: _number(got['heapsUsedMb']),
    bigBlocksMb: _number(got['bigBlocksMb']),
    bigBlocks: (got['bigBlocks'] as num?)?.toInt() ?? 0,
    bigBlocksDetail: got['bigBlocksDetail'] as String?,
    imageMb: _number(got['imageMb']),
    mappedMb: _number(got['mappedMb']),
  );
}

// iPhone and iPad: the app's processor time from iOS (getrusage), since the reading before.
({double seconds, DateTime at})? _lastIos;

Future<AppUsage?> _fromIos(bool recording) async {
  final got = await DeviceHeat.usage(recording: recording);
  if (got == null) {
    usageProblem = 'iOS gave no reading';
    return null;
  }
  usageProblem = null;
  final now = DateTime.now();
  final before = _lastIos;
  _lastIos = (seconds: got.cpuSeconds, at: now);
  if (before == null) return null;
  final wall = now.difference(before.at).inMicroseconds / 1e6;
  if (wall <= 0) return null;
  final cores = Platform.numberOfProcessors;
  return AppUsage(
    cpu: (got.cpuSeconds - before.seconds) / wall / cores * 100,
    cores: cores,
    memoryMb: got.memoryMb,
    heat: got.thermal,
    main: got.main,
  );
}

// The app's processor time from /proc/self/stat (in clock ticks of 1/100 s, Android's and Linux's), since the reading
// before.
({int ticks, DateTime at})? _lastProc;

// The app's memory at that reading, in MB.
double? _lastRssMb;

final _parts = PartsPace();

/// Android: when to read again what the app's memory is made of, and what reading it cost. Android walks every piece
/// of the app's memory for it, and with that every 2 s, most of an idle phone's "App processor" was the recorder's
/// own work. So it's read again when the memory changed, or after 30 s (graphics memory, which often isn't in
/// the app's own number, can change by itself).
@visibleForTesting
class PartsPace {
  double? _at, _highest;
  int _since = 0;
  double _costMs = 0;

  /// Whether the parts are read at this reading, with the memory at [rssMb]: 16 MB from the last time they were, or
  /// 4 MB above the most they were read at, so "Memory at its highest" keeps its parts. [fresh]: nothing before counts.
  bool due(double? rssMb, {bool fresh = false}) {
    if (fresh) _at = _highest = null;
    final at = _at, highest = _highest;
    _since++;
    if (rssMb != null && at != null && highest != null &&
        _since < 15 && (rssMb - at).abs() < 16 && rssMb < highest + 4) {
      return false;
    }
    _since = 0;
    _at = rssMb;
    if (rssMb != null) _highest = max(highest ?? 0, rssMb);
    return true;
  }

  /// Reading the parts took [ms] of the app's processor time.
  void cost(double ms) => _costMs += ms;

  /// The app's processor time between two readings, [ms], without what reading the parts took of it.
  double without(double ms) {
    final own = _costMs;
    _costMs = 0;
    return max(0, ms - own);
  }
}

@visibleForTesting
Future<UsageDetail?> androidMemory({bool fresh = false}) async =>
    _parts.due(_lastRssMb, fresh: fresh) ? _mobileMemory() : null;

Future<AppUsage?> _fromProc() async {
  _lastRssMb = null;
  try {
    final stat = await File('/proc/self/stat').readAsString();
    // The fields after the program's name (which is in brackets and may hold spaces): state, then 10 more, then
    // utime and stime.
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    final ticks = int.parse(fields[11]) + int.parse(fields[12]);
    final now = DateTime.now();
    final before = _lastProc;
    _lastProc = (ticks: ticks, at: now);
    double? memoryMb;
    final status = await File('/proc/self/status').readAsLines();
    for (final line in status) {
      if (line.startsWith('VmRSS:')) {
        final kb = int.tryParse(line.split(RegExp(r'\s+'))[1]);
        if (kb != null) memoryMb = kb / 1024;
      }
    }
    _lastRssMb = memoryMb;
    final used = _parts.without((ticks - (before?.ticks ?? ticks)) * 10);
    if (before == null) return null;
    final seconds = now.difference(before.at).inMicroseconds / 1e6;
    if (seconds <= 0) return null;
    final cores = Platform.numberOfProcessors;
    return AppUsage(
      cpu: used / 1000 / seconds / cores * 100,
      cores: cores,
      memoryMb: memoryMb,
      heat: DeviceHeat.androidReading,
    );
  } catch (_) {
    return null;
  }
}

Future<MachineInfo> readMachine() async {
  if (Platform.isWindows) {
    final got = await Desktop.machine();
    final processor = got?['processor'] as String?;
    return MachineInfo(
      processor: processor == null || processor.isEmpty ? null : processor,
      cores: Platform.numberOfProcessors,
      graphicsCards: [for (final c in (got?['graphicsCards'] as List<Object?>?) ?? const []) if (c is String) c],
    );
  }
  if (Platform.isIOS) return MachineInfo(processor: await DeviceHeat.model(), cores: Platform.numberOfProcessors);
  return MachineInfo(cores: Platform.numberOfProcessors);
}

String get operatingSystem => Platform.operatingSystemVersion;

// iPhone, iPad and Android: what the app's memory is made of (AppDelegate.swift's "memory", MainActivity.kt's
// "destinova/memory"), plus the picture files the app keeps itself. On a phone the graphics memory (what's drawn,
// pictures on screen) is part of the app's total, unlike a computer's graphics card.
Future<UsageDetail?> _mobileMemory() async {
  final parts = <(String, double)>[];
  void add(String name, Object? mb) {
    if (mb is num && mb > 0) parts.add((name, mb.toDouble()));
  }

  try {
    if (Platform.isIOS) {
      final got = await const MethodChannel('destinova/device').invokeMapMethod<String, Object?>('memory');
      if (got == null) return null;
      final total = _number(got['total']), graphics = _number(got['graphics']), heap = _number(got['nativeHeap']);
      add('graphics (what\'s drawn, pictures on screen, blurs)', graphics);
      add('native code (Flutter\'s engine, voice engine, plugins)', heap);
      if (total != null) add('Dart (the app\'s own) and the rest', total - (graphics ?? 0) - (heap ?? 0));
      add('of all that, compressed by iOS', got['compressed']);
    } else {
      final got = await const MethodChannel('destinova/memory').invokeMapMethod<String, Object?>('parts');
      if (got == null) return null;
      if (_number(got['cpu-ms']) case final ms?) _parts.cost(ms);
      add('graphics (what\'s drawn, pictures on screen, blurs)', got['graphics']);
      add('native code (Flutter\'s engine, voice engine, plugins)', got['native-heap']);
      add('Dart (the app\'s own) and other', got['private-other']);
      add('Java', got['java-heap']);
      add('program code', got['code']);
      add('stacks', got['stack']);
      add('system', got['system']);
      add('total as Android counts it (PSS)', got['total-pss']);
    }
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
  add('picture files kept (chats)', Pictures.instance.keptBytes / (1 << 20));
  add('picture files kept (link cards)', Pictures.linkPictureBytes / (1 << 20));
  return UsageDetail(memoryParts: parts);
}
