// A browser doesn't tell a page how much it uses (see app_usage.dart).
import 'app_usage.dart';

Future<AppUsage?> readAppUsage() async => null;
Future<UsageDetail?> readUsageDetail() async => null;

String? get usageProblem => null;

Future<MachineInfo> readMachine() async => const MachineInfo();

String get operatingSystem => 'Browser';
