import 'dart:io';

Future<bool>? _installed;

/// Whether Windows' HEVC Video Extensions are installed (the free one from the PC's maker or the paid one), checked
/// once. Always true off Windows, and when it can't be told.
Future<bool> hevcExtensionInstalled() => _installed ??= () async {
  if (!Platform.isWindows) return true;
  try {
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      "if (Get-AppxPackage -Name '*HEVCVideoExtension*') { 'yes' } else { 'no' }",
    ]).timeout(const Duration(seconds: 15));
    return '${result.stdout}'.trim() != 'no';
  } catch (_) {
    return true;
  }
}();
