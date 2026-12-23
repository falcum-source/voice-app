// How much the app itself uses (processor, graphics card, memory) and what it runs on, for the performance report
// (performance.dart). The Windows app reads Windows' own counters (windows/runner/usage.cpp: the same numbers as Task
// Manager and Performance Monitor); Android reads the app's processor time from the system; the iPhone app its
// processor time, memory and how hot iOS says the device is (device_heat.dart); the website has none of it.
import 'app_usage_io.dart' if (dart.library.js_interop) 'app_usage_web.dart' as impl;

/// One kind of graphics card engine's use by the app: the busiest of the app's engines of that kind on that card.
class GpuUse {
  const GpuUse(this.adapter, this.engine, this.percent);
  final String adapter;

  /// Windows' engine type: "3D" (drawing the app), "VideoEncode" (sending a shared screen), "VideoDecode" (playing
  /// one), "Copy", and others.
  final String engine;
  final double percent;
}

class AppUsage {
  const AppUsage({
    this.cpu,
    this.systemCpu,
    required this.cores,
    this.memoryMb,
    this.privateRamMb,
    this.gpuMemoryMb,
    this.gpu = const [],
    this.heat,
    this.main,
  });

  /// Phone or tablet thermal state (0 normal, 1 warm, 2 hot, 3 very hot; DeviceHeat.nameOf).
  final int? heat;

  /// iPhone and iPad, while a report records.
  final MainThread? main;

  /// The app's processor use, of the whole processor (every core busy = 100). Task Manager shows the same.
  final double? cpu;

  /// The whole computer's processor use, the same way.
  final double? systemCpu;

  /// Logical processors.
  final int cores;

  /// Private commit on Windows, platform memory counter elsewhere.
  final double? memoryMb;
  final double? gpuMemoryMb;

  /// Private working set on Windows. The separate memoryMb counter includes paged-out memory.
  final double? privateRamMb;

  String get memoryLabel => privateRamMb == null
      ? 'Memory: ${memoryMb?.round() ?? '?'} MB'
      : 'Private RAM: ${privateRamMb!.toStringAsFixed(1)} MB';

  final List<GpuUse> gpu;

  /// The app's processor use with one core = 100 (as Performance Monitor's "% Processor Time" shows it).
  double? get cpuOfOneCore => cpu == null ? null : cpu! * cores;

  /// The busiest engine of [engine]'s kind on any card; null when there's none.
  double? gpuEngine(String engine) {
    double? top;
    for (final g in gpu) {
      if (g.engine == engine && (top == null || g.percent > top)) top = g.percent;
    }
    return top;
  }

  /// The busiest engine of any kind (Task Manager's "GPU" column).
  double? get gpuBusiest {
    double? top;
    for (final g in gpu) {
      if (top == null || g.percent > top) top = g.percent;
    }
    return top;
  }
}

/// The iPhone app's main thread since the reading before (it makes Flutter's frames, but also does the touches, the
/// keyboard and much of what plugins ask of iOS), and how fast the screen is let to be.
class MainThread {
  const MainThread({required this.times, required this.longestMs, this.maxHz, this.lowPower = false});

  /// How many times it was busy for more than 8 ms at a stretch (one picture on a 120 Hz screen), and the longest.
  final int times;
  final double longestMs;

  /// The most pictures a second the screen can show, and whether Low Power Mode is on (which halves 120). Flutter
  /// hears how fast the screen is only when the app starts.
  final int? maxHz;
  final bool lowPower;

  /// From what the app's own iOS part answers (AppDelegate.swift); null from one that doesn't know it.
  static MainThread? of(Map<String, Object?> got) {
    final times = got['busyTimes'], longest = got['busyLongestMs'], hz = got['maxHz'];
    if (times is! int || longest is! num) return null;
    return MainThread(
      times: times,
      longestMs: longest.toDouble(),
      maxHz: hz is int ? hz : null,
      lowPower: got['lowPower'] == true,
    );
  }
}

/// Where the app's processor time and memory go (Windows; the memory also on phones), while the performance report
/// records.
class UsageDetail {
  const UsageDetail({
    this.threads = const [],
    this.threadCount = 0,
    this.workingSetMb,
    this.privateMb,
    this.heapsMb,
    this.heapsUsedMb,
    this.bigBlocksMb,
    this.bigBlocks = 0,
    this.bigBlocksDetail,
    this.imageMb,
    this.mappedMb,
    this.memoryParts = const [],
  });

  /// iPhone, iPad and Android: what the app's memory is made of, in MB, biggest first (see app_usage_io.dart).
  final List<(String, double)> memoryParts;

  /// The busiest threads since the reading before: name (with the program file it runs from) and percent of one core.
  final List<({String name, double percent})> threads;
  final int threadCount;

  /// In the computer's memory now; the app's own memory; of that in Windows' heaps (native code's), and how much of
  /// the heaps is handed out; of the own memory in blocks of 16 MB or more, and how many; program files; mapped files.
  final double? workingSetMb, privateMb, heapsMb, heapsUsedMb, bigBlocksMb, imageMb, mappedMb;
  final int bigBlocks;

  /// Windows: each block of 16 MB or more, biggest first ("17 MB of 64 reserved (graphics), 16 MB").
  final String? bigBlocksDetail;
}

/// See [UsageDetail]; null where it can't be read, and on Android while the memory is much like it was when its parts
/// were last read (that costs a phone more than the rest of a reading: PartsPace in app_usage_io.dart). [fresh]: they're
/// read whatever came before, for a new recording.
Future<UsageDetail?> readUsageDetail({bool fresh = false}) => impl.readUsageDetail(fresh: fresh);

/// What the app runs on.
class MachineInfo {
  const MachineInfo({this.processor, this.cores, this.graphicsCards = const []});
  final String? processor;
  final int? cores;
  final List<String> graphicsCards;
}

/// The app's use since the reading before; null where it can't be read (or on the first reading). [recording]: with
/// what's only read for a report.
Future<AppUsage?> readAppUsage({bool recording = false}) => impl.readAppUsage(recording: recording);

/// Why the last reading had nothing (Windows only); null when it had something, or on other devices.
String? get usageProblem => impl.usageProblem;

Future<MachineInfo> readMachine() => impl.readMachine();

/// The operating system, as this device names it.
String get operatingSystem => impl.operatingSystem;
