import 'dart:async';

enum CableStatus { missing, unavailable, ready, detected, store, restart }

/// Keep a single install in progress across page changes. Only a deliberate
/// setup action may start WinGet. A status check never downloads anything.
class CableSetup {
  CableSetup(this.check, this.install, {this.delay = const Duration(seconds: 1)});

  final Future<CableStatus> Function() check;
  final Future<bool> Function() install;
  final Duration delay;
  Future<CableStatus>? _pending;

  Future<CableStatus> run({bool requested = false}) {
    final current = _pending;
    if (current != null) return current;
    if (!requested) return check();
    return _pending = _setup().whenComplete(() => _pending = null);
  }

  Future<CableStatus> _setup() async {
    final before = await check();
    if (before != CableStatus.missing) return before;
    final installed = await install();
    for (var i = 0; i < 10; i++) {
      final status = await check();
      if (status != CableStatus.missing) return status;
      if (!installed) return CableStatus.store;
      await Future<void>.delayed(delay);
    }
    return CableStatus.restart;
  }
}

// Apple can repeat DeviceID inside Properties or put ConnectionType first.
// Keep the two keys within the same device dictionary.
List<int> usbDeviceIds(String plist) {
  final ids = <int>{};
  final id = RegExp(r'<key>DeviceID</key>\s*<integer>(\d+)</integer>');
  final usb = RegExp(r'<key>ConnectionType</key>\s*<string>USB</string>');
  var depth = 0;
  var start = 0;
  for (final tag in RegExp(r'</?dict>').allMatches(plist)) {
    if (tag[0] == '<dict>') {
      if (++depth == 2) start = tag.end;
    } else if (depth-- == 2) {
      final entry = plist.substring(start, tag.start);
      final match = id.firstMatch(entry);
      if (match != null && usb.hasMatch(entry)) ids.add(int.parse(match[1]!));
    }
  }
  return ids.toList();
}
