// The bytes of files and videos on the website, left in the browser's own memory: each trip into the app's (WebAssembly's)
// and back is copied byte by byte while the page stands still.
export 'browser_bytes_stub.dart' if (dart.library.js_interop) 'browser_bytes_web.dart';
