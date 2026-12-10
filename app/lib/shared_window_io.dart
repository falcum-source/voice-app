import 'dart:ffi';
import 'dart:io';

/// Whether the shared window [sourceId] (its window handle, as WebRTC lists it) is still open; null where that
/// can't be told (not Windows, or not a window handle).
bool? sharedWindowOpen(String sourceId) {
  if (!Platform.isWindows) return null;
  final handle = int.tryParse(sourceId);
  if (handle == null || handle == 0) return null;
  try {
    return (_isWindow ??= DynamicLibrary.open('user32.dll')
            .lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsWindow'))(handle) !=
        0;
  } catch (_) {
    return null;
  }
}

int Function(int)? _isWindow;
