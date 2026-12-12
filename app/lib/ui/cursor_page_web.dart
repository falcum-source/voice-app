import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Sets the cursor on the page's Flutter view (where Flutter sets its own), trying each value in turn: a browser
/// keeps the last one it understands.
void setPageCursor(List<String> values) {
  final document = globalContext['document'] as JSObject?;
  if (document == null) return;
  final view = document.callMethod<JSObject?>('querySelector'.toJS, 'flutter-view'.toJS) ??
      document['body'] as JSObject?;
  final style = view?['style'] as JSObject?;
  if (style == null) return;
  for (final value in values) {
    style['cursor'] = value.toJS;
  }
}
