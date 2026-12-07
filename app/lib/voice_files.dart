// Voice messages' sound on each platform: the apps record to and play from files kept with the app's temporary files,
// the website from blobs in the page.
export 'voice_files_io.dart' if (dart.library.js_interop) 'voice_files_web.dart';
