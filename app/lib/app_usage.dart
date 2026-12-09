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
    this.gpuMemoryMb,
    this.gpu = const [],
    this.heat,
  });

  /// iPhone and iPad: iOS's thermal state (0 normal, 1 warm, 2 hot, 3 very hot; DeviceHeat.nameOf).
  final int? heat;

  /// The app's processor use, of the whole processor (every core busy = 100). Task Manager shows the same.
  final double? cpu;

  /// The whole computer's processor use, the same way.
  final double? systemCpu;

  /// Logical processors.
  final int cores;

  /// The app's own memory, and its memory on graphics cards.
  final double? memoryMb;
  final double? gpuMemoryMb;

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

/// What the app runs on.
class MachineInfo {
  const MachineInfo({this.processor, this.cores, this.graphicsCards = const []});
  final String? processor;
  final int? cores;
  final List<String> graphicsCards;
}

/// The app's use since the reading before; null where it can't be read (or on the first reading).
Future<AppUsage?> readAppUsage() => impl.readAppUsage();

/// Why the last reading had nothing (Windows only); null when it had something, or on other devices.
String? get usageProblem => impl.usageProblem;

Future<MachineInfo> readMachine() => impl.readMachine();

/// The operating system, as this device names it.
String get operatingSystem => impl.operatingSystem;
