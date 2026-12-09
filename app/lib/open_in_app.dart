// Opening the Windows app from the website (destinova://invite/CODE, which its installer registers): the website
// can't tell whether the app is installed, so it just tries, like Discord's invite pages. Does nothing in the apps.
export 'open_in_app_stub.dart' if (dart.library.js_interop) 'open_in_app_web.dart';
