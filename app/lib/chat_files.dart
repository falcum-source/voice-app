// The newest messages of the chats opened lately, a small file for each in the apps. In the settings file they
// slowed down every saved setting: Windows writes that file whole each time. The website still keeps them there.
export 'chat_files_io.dart' if (dart.library.js_interop) 'chat_files_web.dart';
