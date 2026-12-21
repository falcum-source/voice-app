import 'dart:io';

import 'package:cronet_http/cronet_http.dart' as android;
import 'package:cupertino_http/cupertino_http.dart' as apple;
import 'package:http/http.dart' as http;
import 'package:win_http/win_http.dart';

// Only initialized after a failed connection. The OS handles TLS validation and proxy settings.
// Share Cronet's worker threads across requests, without a disk cache or cookies.
final _engine = android.CronetEngine.build(cacheMode: android.CacheMode.disabled);

http.Client Function()? get systemClient {
  if (Platform.isWindows) return WinHttpClient.defaultConfiguration;
  if (Platform.isAndroid) return () => android.CronetClient.fromCronetEngine(_engine);
  if (Platform.isIOS) {
    return () => apple.CupertinoClient.fromSessionConfiguration(
      apple.URLSessionConfiguration.ephemeralSessionConfiguration()
        ..cache = null
        ..httpShouldSetCookies = false,
    );
  }
  return null;
}
