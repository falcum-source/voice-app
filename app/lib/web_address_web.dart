import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Shows [path] in the address bar instead of the current address, without reloading (website only).
void replaceWebAddress(String path) {
  final history = globalContext['history'] as JSObject?;
  history?.callMethodVarArgs<JSAny?>('replaceState'.toJS, [null, ''.toJS, path.toJS]);
}

/// The address the website was opened at. (`Uri.base` is the page's base address, not the address bar.)
String? webAddress() {
  final location = globalContext['location'] as JSObject?;
  return (location?['href'] as JSString?)?.toDart;
}
