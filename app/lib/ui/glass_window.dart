// The Windows app's see-through window: Windows itself blurs what's behind the app (the desktop and other windows)
// and the app's panels let it show through. Windows does the blur in its own compositor on the graphics card, as it
// does for the Start menu, so it costs the app nothing per frame. Not on the website or phones (see the stub).
export 'glass_window_stub.dart' if (dart.library.io) 'glass_window_io.dart';
