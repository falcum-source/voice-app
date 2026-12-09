// Profile pictures and banners kept on this device between launches, so they show at once instead of downloading
// again every time the app starts (the website has none: the browser keeps its own).
export 'picture_cache_io.dart' if (dart.library.js_interop) 'picture_cache_web.dart';
