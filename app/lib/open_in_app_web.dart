import 'dart:async';

import 'package:web/web.dart' as web;

/// Opens [address] (destinova://…) in the installed Windows app. From a hidden frame, so that when the app isn't
/// installed nothing happens (the browser stays on the page instead of showing an error page).
void openInstalledApp(String address) {
  final frame = web.document.createElement('iframe') as web.HTMLIFrameElement;
  frame.style.display = 'none';
  web.document.body?.append(frame);
  frame.src = address;
  Timer(const Duration(seconds: 5), () => frame.remove());
}
