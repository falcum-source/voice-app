import 'dart:ffi';
import 'dart:io';

/// Available only on Windows runners that export the lock-free reading.
/// Older runners continue to use the microphone method channel.
final int Function()? readMicLevel = _lookup();

int Function()? _lookup() {
  if (!Platform.isWindows) return null;
  try {
    return DynamicLibrary.executable().lookupFunction<Int64 Function(), int Function()>(
      'destinova_mic_loud_ago',
      isLeaf: true,
    );
  } on ArgumentError {
    return null;
  }
}
