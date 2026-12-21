import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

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

/// Sets the website's tab icon to [png] (the logo in the appearance's colours, see app_logo.dart).
void setPageIcon(Uint8List png) {
  final document = globalContext['document'] as JSObject?;
  if (document == null) return;
  try {
    final url = 'data:image/png;base64,${base64Encode(png)}';
    final links = document.callMethod<JSObject>('querySelectorAll'.toJS, 'link[rel="icon"]'.toJS);
    final count = (links['length'] as JSNumber).toDartInt;
    if (count == 0) {
      final link = document.callMethod<JSObject>('createElement'.toJS, 'link'.toJS);
      link['rel'] = 'icon'.toJS;
      link['type'] = 'image/png'.toJS;
      link['href'] = url.toJS;
      (document['head'] as JSObject).callMethod<JSAny?>('appendChild'.toJS, link);
      return;
    }
    for (var i = 0; i < count; i++) {
      (links.callMethod<JSObject>('item'.toJS, i.toJS))['href'] = url.toJS;
    }
  } catch (_) {}
}

/// The browser's time zone (e.g. Europe/Brussels), or '' when it can't tell.
String browserTimeZone() {
  try {
    final intl = globalContext['Intl'] as JSObject?;
    final format = intl?.callMethod<JSObject>('DateTimeFormat'.toJS);
    final options = format?.callMethod<JSObject>('resolvedOptions'.toJS);
    return (options?['timeZone'] as JSString?)?.toDart ?? '';
  } catch (_) {
    return '';
  }
}
