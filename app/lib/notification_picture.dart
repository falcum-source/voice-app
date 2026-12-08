// A profile picture for an iPhone notification: iOS takes a notification's picture from a file, so the apps write it
// to a temporary one (a new one each time: iOS moves it away once shown). The website has none.
export 'notification_picture_io.dart' if (dart.library.js_interop) 'notification_picture_web.dart';
