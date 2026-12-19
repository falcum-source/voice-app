// The website has no "Connect your phone to your PC" (phone_link_io.dart): these do nothing there.
import 'dart:async';
import 'dart:typed_data';

import 'phone_usb.dart';

String linkHostName() => '';

Future<List<String>> linkAddresses() async => const [];

class LinkConnection {
  String get route => '';
  Stream<(int, Uint8List)> get messages => const Stream.empty();
  void close() {}
}

Future<LinkConnection?> openLink(List<String> ips, int port, Uint8List key, {bool video = false}) async => null;

List<String> linkSoundOutputs() => const [];

class LinkSound {
  LinkSound(this.output);
  final int? output;
  void play(int rate, int channels, Uint8List samples, {double volume = 1}) {}
  void dispose() {}
}

final cableSetup = CableSetup(() async => CableStatus.unavailable, () async => false);
