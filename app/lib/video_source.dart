// Making a video player from a video's bytes: the apps play it from a file kept with the app's temporary files, the
// website from a blob in the page.
export 'video_source_io.dart' if (dart.library.js_interop) 'video_source_web.dart';
