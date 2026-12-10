import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Puts "(count)" before the website's tab title (website only).
void setUnreadInTitle(int count) {
  final document = globalContext['document'] as JSObject?;
  if (document == null) return;
  final current = (document['title'] as JSString?)?.toDart ?? '';
  final plain = current.replaceFirst(RegExp(r'^\(\d+\+?\) '), '');
  document['title'] = (count > 0 ? '(${count > 99 ? '99+' : count}) $plain' : plain).toJS;
}

/// Whether the website's tab is open and in front.
bool pageInFront() {
  final document = globalContext['document'] as JSObject?;
  if (document == null) return true;
  final visible = (document['visibilityState'] as JSString?)?.toDart != 'hidden';
  final focused = document.callMethod<JSBoolean?>('hasFocus'.toJS)?.toDart ?? true;
  return visible && focused;
}


/// The whole browser page full screen (as a video player's full screen button does), or back.
void setPageFullScreen(bool on) {
  final document = globalContext['document'] as JSObject?;
  if (document == null) return;
  try {
    final already = document['fullscreenElement'] != null;
    if (on && !already) {
      final page = document['documentElement'] as JSObject?;
      // Refused (e.g. no click just before): it stays in the window.
      page?.callMethod<JSPromise?>('requestFullscreen'.toJS)?.toDart.ignore();
    } else if (!on && already) {
      document.callMethod<JSPromise?>('exitFullscreen'.toJS)?.toDart.ignore();
    }
  } catch (_) {}
}
