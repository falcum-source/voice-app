// Invite and friend links that open the app from outside it: on Android and the iPhone a pressed
// https://destinovacall.com/invite/CODE (or …/add/CODE) link opens the app instead of the browser (App Links and
// Universal Links, which Flutter hands over as a route); on Windows the website opens destinova://invite/CODE, which
// the installer registers (windows/runner/links_windows.h; an app that's already open is given the link instead of a
// second window opening). They wait here until the home screen takes them (signed in, see home_screen.dart).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class IncomingLinks with WidgetsBindingObserver {
  IncomingLinks._();
  static final instance = IncomingLinks._();

  static const _channel = MethodChannel('destinova/links');

  final _waiting = <String>[];
  void Function(String link)? _listener;
  bool _started = false;

  static bool get _phone =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  static bool get _windows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Starts listening. Called first thing in main(), so a link the app was opened with isn't missed.
  void start() {
    if (_started) return;
    _started = true;
    if (_phone) {
      // Before the app's own screens, so these links don't go to its navigator (which has no such pages).
      WidgetsBinding.instance.addObserver(this);
      final first = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
      if (isAppLinkAddress(first)) _add(first);
    }
    if (_windows) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'link' && call.arguments is String) _add(call.arguments as String);
      });
      unawaited(_channel.invokeMethod<String>('take').then((link) {
        if (link != null) _add(link);
      }).catchError((Object _) => null));
    }
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final address = routeInformation.uri.toString();
    if (!isAppLinkAddress(address)) return false;
    _add(address);
    return true;
  }

  void _add(String link) {
    final listener = _listener;
    if (listener != null) {
      listener(link);
    } else {
      _waiting.add(link);
    }
  }

  /// [onLink] gets every link from now on, and the ones that came before (only the newest, as the rest are stale).
  void listen(void Function(String link) onLink) {
    _listener = onLink;
    if (_waiting.isEmpty) return;
    final link = _waiting.last;
    _waiting.clear();
    onLink(link);
  }

  void stopListening(void Function(String link) onLink) {
    if (_listener == onLink) _listener = null;
  }
}

/// Whether [address] is an invite or friend link handed to the app: https://…/invite/CODE, a route /invite/CODE, or
/// destinova://invite/CODE (and the same with add).
bool isAppLinkAddress(String address) => appLinkParts(address) != null;

/// The kind (invite or add) and code of such a link, or null.
(String, String)? appLinkParts(String address) {
  final uri = Uri.tryParse(address.trim());
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  final List<String> parts;
  if (scheme == 'destinova' || scheme == 'destinova-test') {
    parts = [if (uri.host.isNotEmpty) uri.host, ...uri.pathSegments].where((s) => s.isNotEmpty).toList();
  } else if (scheme.isEmpty || scheme == 'https' || scheme == 'http') {
    parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  } else {
    return null;
  }
  if (parts.length != 2) return null;
  final kind = parts[0].toLowerCase();
  if (kind != 'invite' && kind != 'add') return null;
  if (!RegExp(r'^[A-Za-z0-9-]{4,40}$').hasMatch(parts[1])) return null;
  return (kind, parts[1]);
}
