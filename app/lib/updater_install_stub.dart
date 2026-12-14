// The browser version never installs anything.
Future<String?> download(Uri url, String sha256, void Function(double progress) onProgress) async => null;
Future<void> run(String path) async {}
Future<void> clear() async {}
Future<bool> canInstall() async => false;
Future<void> openInstallSettings() async {}
Future<bool> oldAppInstalled() async => false;
Future<void> openOldApp() async {}
