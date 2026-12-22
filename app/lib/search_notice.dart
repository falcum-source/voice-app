// Android's notification "Searching 2v2" while COM looks for a match (com_watch.dart). Android soon freezes an app that
// isn't in front, unless it runs a service with a notification: SearchService.kt.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SearchNotice {
  SearchNotice({required this.onLeave});

  static const _channel = MethodChannel('destinova/search');

  /// The notification's button.
  final Future<void> Function() onLeave;
  String? _shown;

  /// Shows [title], counting down to [until], with a button [leave] to leave the queue. Asking again for the one
  /// that's there does nothing, and one that Android refused (it has to start while the app is in front) is tried again.
  void show(String title, {DateTime? until, String? leave}) {
    if (_shown == title) return;
    _shown = title;
    _channel.setMethodCallHandler(_event);
    unawaited(_show(title, {'title': title, 'until': until?.millisecondsSinceEpoch, 'leave': leave}));
  }

  Future<void> _show(String title, Map<String, Object?> notice) async {
    var shown = false;
    try {
      shown = await _channel.invokeMethod<bool>('show', notice) ?? false;
    } catch (e) {
      debugPrint('Search notification: $e');
    }
    if (!shown && _shown == title) _shown = null;
  }

  void hide() {
    if (_shown == null) return;
    _shown = null;
    unawaited(
      _channel.invokeMethod<void>('hide').catchError((Object e) => debugPrint('Search notification: $e')),
    );
  }

  Future<void> _event(MethodCall call) async {
    if (call.method == 'ended') _shown = null;
    if (call.method == 'leave') await onLeave();
  }
}
