// Whether a window shared from the Windows app is still open (see VoiceController's window check). Not on the
// website or phones (see the stub).
export 'shared_window_stub.dart' if (dart.library.io) 'shared_window_io.dart';
