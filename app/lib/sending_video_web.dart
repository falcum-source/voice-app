import 'dart:typed_data';

class SendingVideo {
  SendingVideo._(this.type, this.length);
  final String type;
  final int length;
  String get path => '';
  static Future<SendingVideo?> take(String path) async => null;
  Future<Uint8List> read([int from = 0, int? to]) => throw UnsupportedError('No files here');
  Future<SendingVideo?> sealed(Future<bool> Function(String from, String to) seal) async => null;
  void discard() {}
}

Future<void> clearSendingVideos() async {}
