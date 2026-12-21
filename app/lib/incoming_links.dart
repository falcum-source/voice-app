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

  String? _waiting;
  void Function(String link)? _listener;
  bool _started = false;
  String? _server;

  bool _accepts(String address) => appLinkParts(address, server: _server) != null;

  static bool get _phone =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  static bool get _windows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Starts listening. Called first thing in main(), so a link the app was opened with isn't missed.
  void start({String? server}) {
    if (_started) return;
    _server = server;
    _started = true;
    if (_phone) {
      // Before the app's own screens, so these links don't go to its navigator (which has no such pages).
      WidgetsBinding.instance.addObserver(this);
      final first = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
      if (_accepts(first)) _add(first);
    }
    if (_windows) {
      var received = false;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'link' && call.arguments is String && _accepts(call.arguments as String)) {
          received = true;
          _add(call.arguments as String);
        }
      });
      unawaited(_channel.invokeMethod<String>('take').then((link) {
        if (!received && link != null && _accepts(link)) _add(link);
      }).catchError((Object _) => null));
    }
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final address = routeInformation.uri.toString();
    if (!_accepts(address)) return false;
    _add(address);
    return true;
  }

  void _add(String link) {
    final listener = _listener;
    if (listener != null) {
      listener(link);
    } else {
      _waiting = link;
    }
  }

  /// [onLink] gets every link from now on, and the ones that came before (only the newest, as the rest are stale).
  void listen(void Function(String link) onLink) {
    _listener = onLink;
    final link = _waiting;
    _waiting = null;
    if (link != null) onLink(link);
  }

  void stopListening(void Function(String link) onLink) {
    if (_listener == onLink) _listener = null;
  }
}

/// Whether [address] is an invite or friend link handed to the app: https://…/invite/CODE, a route /invite/CODE, or
/// destinova://invite/CODE (and the same with add).
bool isAppLinkAddress(String address) => appLinkParts(address) != null;

/// The kind (invite or add) and code of such a link, or null.
(String, String)? appLinkParts(String address, {String? server, bool webOnly = false}) {
  var text = address.trim();
  final own = server == null ? null : Uri.tryParse(server);
  // A copied invite often lacks the protocol. Keep the same host, port and path validation as a full URL.
  if (webOnly && !text.startsWith('/') && !text.contains('://')) {
    text = '${own?.scheme == 'http' ? 'http' : 'https'}://$text';
  }
  final uri = Uri.tryParse(text);
  if (uri == null || uri.userInfo.isNotEmpty) return null;
  try {
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (uri.scheme == 'https' || uri.scheme == 'http') {
      String host(Uri url) => url.host.replaceFirst(RegExp(r'^www\.'), '');
      if (own != null && host(uri) == host(own) && uri.port == own.port) {
        final prefix = own.pathSegments.where((s) => s.isNotEmpty).toList();
        if (prefix.isNotEmpty) {
          if (!listEquals(prefix, parts.take(prefix.length).toList())) return null;
          parts.removeRange(0, prefix.length);
        }
      } else {
        final official = host(uri) == 'destinovacall.com' || (server == null && host(uri) == 'test.destinovacall.com');
        if (!official || uri.hasPort) return null;
      }
    } else if (webOnly) {
      return null;
    } else if (uri.scheme == 'destinova' || uri.scheme == 'destinova-test') {
      if (uri.hasPort) return null;
      if (uri.host.isNotEmpty) parts.insert(0, uri.host);
    } else if (uri.hasScheme || uri.hasAuthority) {
      return null;
    }
    if (parts.length != 2) return null;
    final kind = parts[0].toLowerCase();
    if (kind != 'invite' && kind != 'add') return null;
    // Custom server invites can be as short as three letters or digits.
    final shortInvite = kind == 'invite' && RegExp(r'^[A-Za-z0-9]{3}$').hasMatch(parts[1]);
    if (!shortInvite && !RegExp(r'^[A-Za-z0-9-]{4,40}$').hasMatch(parts[1])) return null;
    return (kind, parts[1]);
  } on FormatException {
    // Invalid UTF-8 in a path segment can fail decoding even after Uri.tryParse succeeds.
    return null;
  }
}
