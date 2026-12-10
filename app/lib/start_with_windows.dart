// "Open Destinova when Windows starts" (Settings → App settings): the Windows app only. Off until you turn it on.
export 'start_with_windows_stub.dart' if (dart.library.io) 'start_with_windows_io.dart';
