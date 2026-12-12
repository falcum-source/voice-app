// The apps' own use (see app_usage.dart): Windows from its counters, Android from /proc.
import 'dart:io';

import 'app_usage.dart';
import 'desktop.dart';
import 'device_heat.dart';

double? _number(Object? value) => value is num && value >= 0 ? value.toDouble() : null;

String? usageProblem;

Future<AppUsage?> readAppUsage() async {
  if (Platform.isWindows) {
    Map<Object?, Object?>? got;
    try {
      got = await Desktop.usage();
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
      gpuMemoryMb: _number(got['gpuMemoryMb']),
      gpu: [
        for (final e in (got['gpu'] as List<Object?>?) ?? const [])
          if (e is Map)
            GpuUse(e['adapter'] as String? ?? '', e['engine'] as String? ?? '', _number(e['percent']) ?? 0),
      ],
    );
  }
  if (Platform.isAndroid || Platform.isLinux) return _fromProc();
  if (Platform.isIOS) return _fromIos();
  return null;
}

Future<UsageDetail?> readUsageDetail() async {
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

Future<AppUsage?> _fromIos() async {
  final got = await DeviceHeat.usage();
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
  );
}

// The app's processor time from /proc/self/stat (in clock ticks of 1/100 s, Android's and Linux's), since the reading
// before.
({int ticks, DateTime at})? _lastProc;

Future<AppUsage?> _fromProc() async {
  try {
    final stat = await File('/proc/self/stat').readAsString();
    // The fields after the program's name (which is in brackets and may hold spaces): state, then 10 more, then
    // utime and stime.
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    final ticks = int.parse(fields[11]) + int.parse(fields[12]);
    final now = DateTime.now();
    final before = _lastProc;
    _lastProc = (ticks: ticks, at: now);
    if (before == null) return null;
    final seconds = now.difference(before.at).inMicroseconds / 1e6;
    if (seconds <= 0) return null;
    final cores = Platform.numberOfProcessors;
    double? memoryMb;
    final status = await File('/proc/self/status').readAsLines();
    for (final line in status) {
      if (line.startsWith('VmRSS:')) {
        final kb = int.tryParse(line.split(RegExp(r'\s+'))[1]);
        if (kb != null) memoryMb = kb / 1024;
      }
    }
    return AppUsage(
      cpu: (ticks - before.ticks) / 100 / seconds / cores * 100,
      cores: cores,
      memoryMb: memoryMb,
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
