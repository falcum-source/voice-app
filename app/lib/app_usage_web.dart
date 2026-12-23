// A browser doesn't tell a page how much it uses (see app_usage.dart).
import 'app_usage.dart';

Future<AppUsage?> readAppUsage({bool recording = false}) async => null;
Future<UsageDetail?> readUsageDetail({bool fresh = false}) async => null;

String? get usageProblem => null;

Future<MachineInfo> readMachine() async => const MachineInfo();

String get operatingSystem => 'Browser';
