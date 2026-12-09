// Windows' H.265 decoder (the HEVC Video Extensions, from the Microsoft Store): without it, a stream in H.265 plays
// on the processor with FFmpeg's decoder (shipped with the app) instead of on the graphics card. Only the Windows
// app checks (see the io file); elsewhere it counts as there.
export 'hevc_extension_stub.dart' if (dart.library.io) 'hevc_extension_io.dart';
