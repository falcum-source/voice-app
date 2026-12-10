// Saving a file sent in a chat: on a computer where you choose (Downloads to start with), on Android opened with an
// app that can (Android's own "Open with"), on an iPhone into the app's folder in the Files app, and on the website
// as the browser's own download. Pictures and videos (saveMedia) go into a phone's photos instead.
export 'file_saver_io.dart' if (dart.library.js_interop) 'file_saver_web.dart';
