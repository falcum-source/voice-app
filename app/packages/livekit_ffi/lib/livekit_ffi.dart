// livekit_client uses livekit_ffi, a native (Rust) library, only for LiveKit's data streams and RPC. The app has neither
// (its messages in a call are plain data packets), yet every Room loaded the library and started its threads. This
// package has the same name and the parts of its interface that livekit_client names, without a library: sending a
// stream fails, and packets of a stream someone else sends are dropped. pubspec.yaml's dependency_overrides puts it in
// place. After an update of livekit_client, compare with the real package: a changed interface doesn't compile.
import 'dart:async';
import 'dart:typed_data';

Never _none() => throw UnsupportedError('LiveKit data streams are left out of this app (packages/livekit_ffi).');

String buildVersion() => _none();

enum OperationType { create, update, delete, reaction }

enum EncryptionType { none, gcm, custom }

enum ClientCapability { unused, packetTrailer, compressionDeflateRaw }

abstract class RemoteParticipantRegistryDelegate {
  int remoteClientProtocol(String identity);
  List<ClientCapability> remoteCapabilities(String identity);
  List<String> remoteIdentities();
}

abstract class DataStreamException implements Exception {}

class AlreadyClosedDataStreamException extends DataStreamException {}

class AbnormalEndDataStreamException extends DataStreamException {}

class Utf8DataStreamException extends DataStreamException {}

class LengthExceededDataStreamException extends DataStreamException {}

class IncompleteDataStreamException extends DataStreamException {}

class IoDataStreamException extends DataStreamException {}

class HeaderTooLargeDataStreamException extends DataStreamException {}

class PayloadTooLargeDataStreamException extends DataStreamException {}

class DecompressionDataStreamException extends DataStreamException {}

abstract class EncryptionTypeMismatchDataStreamException extends DataStreamException {
  EncryptionType get expected;
  EncryptionType get received;
}

class StreamTextOptions {
  StreamTextOptions({
    required String topic,
    required Map<String, String> attributes,
    required List<String> destinationIdentities,
    String? id,
    OperationType? operationType,
    int? version,
    String? replyToStreamId,
    List<String>? attachedStreamIds,
    bool? generated,
    int? totalLength,
    bool? compress,
  });
}

class StreamByteOptions {
  StreamByteOptions({
    required String topic,
    required Map<String, String> attributes,
    required List<String> destinationIdentities,
    String? id,
    String? mimeType,
    String? name,
    int? totalLength,
    bool? compress,
  });
}

abstract class TextStreamInfo {
  String get id;
  String get topic;
  int get timestampMs;
  int? get totalLength;
  Map<String, String> get attributes;
  String get mimeType;
  OperationType get operationType;
  int get version;
  String? get replyToStreamId;
  List<String> get attachedStreamIds;
  bool get generated;
  EncryptionType get encryptionType;
}

abstract class ByteStreamInfo {
  String get id;
  String get topic;
  int get timestampMs;
  int? get totalLength;
  Map<String, String> get attributes;
  String get mimeType;
  String get name;
  EncryptionType get encryptionType;
}

abstract class TextStreamWriter {
  TextStreamInfo info();
  Future<void> write({required String text});
  Future<void> close();
  void dispose();
}

abstract class ByteStreamWriter {
  ByteStreamInfo info();
  Future<void> write({required Uint8List data});
  Future<void> close();
  void dispose();
}

abstract class TextStreamReader {
  TextStreamInfo info();
  Future<String?> next();
  void close();
  void dispose();
}

abstract class ByteStreamReader {
  ByteStreamInfo info();
  Future<Uint8List?> next();
  void close();
  void dispose();
}

abstract class PacketAck {
  void complete();
  void fail({required String reason});
  void dispose();
}

abstract class OutgoingPacketBatch {
  List<Uint8List> get packets;
  PacketAck get ack;
}

/// Never has anything to send. LiveKit waits on [nextBatch] until the Room is disposed.
class OutgoingPacketQueue {
  final _closed = Completer<OutgoingPacketBatch?>();
  Future<OutgoingPacketBatch?> nextBatch() => _closed.future;
  void close() {
    if (!_closed.isCompleted) _closed.complete();
  }

  void dispose() {}
}

class OutgoingDataStreamManager {
  Future<TextStreamInfo> sendText({required String text, required StreamTextOptions options}) async => _none();
  Future<ByteStreamInfo> sendBytes({required Uint8List data, required StreamByteOptions options}) async => _none();
  Future<ByteStreamInfo> sendFile({required String path, required StreamByteOptions options}) async => _none();
  Future<TextStreamWriter> streamText({required StreamTextOptions options}) async => _none();
  Future<ByteStreamWriter> streamBytes({required StreamByteOptions options}) async => _none();
  void dispose() {}
}

abstract class OpenedStream {
  String get identity;
  TextStreamReader? get textReader;
  ByteStreamReader? get byteReader;
}

class IncomingStreamQueue {
  Future<OpenedStream?> nextOpenedStream() async => null;
  Future<Object?> nextClosedStream() async => null;
  void close() {}
  void dispose() {}
}

class IncomingDataStreamManager {
  void handlePacketReceived({required Uint8List packet, required EncryptionType encryptionType}) {}
  void abortStreamsFrom({required String identity}) {}
  void abortAllStreams() {}
  Future<int> openStreamCount() async => 0;
  void dispose() {}
}

({OutgoingDataStreamManager manager, OutgoingPacketQueue packets}) polledOutgoingDataStreamManager({
  required RemoteParticipantRegistryDelegate registry,
}) => (manager: OutgoingDataStreamManager(), packets: OutgoingPacketQueue());

({IncomingDataStreamManager manager, IncomingStreamQueue streams}) polledIncomingDataStreamManager({
  int? maxPayloadByteLength,
}) => (manager: IncomingDataStreamManager(), streams: IncomingStreamQueue());
