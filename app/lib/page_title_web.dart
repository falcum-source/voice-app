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
