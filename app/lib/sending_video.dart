// A video about to be sent, in a file of the app's own: it goes up from there a piece at a time, so a long one is never
// whole in the app's memory. The website has no files: there a video is sent from its bytes.
export 'sending_video_io.dart' if (dart.library.js_interop) 'sending_video_web.dart';
