// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/data_stream/data_streams_native.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as lk;

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  setUp(() {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
  });

  test('a room works without LiveKit\'s native library, and leaves out only its data streams', () async {
    final room = Room();
    final streams = NativeDataStreams(room);
    if (Platform.isLinux) {
      expect(File('/proc/self/maps').readAsStringSync(), isNot(contains('livekit_ffi')), reason: 'the library is loaded');
    }
    var heard = 0;
    streams.registerTextStreamHandler('chat', (_, _) => heard++);
    streams.handleIncomingPacket(
      lk.DataPacket(
        streamHeader: lk.DataStream_Header(streamId: 'one', topic: 'chat', textHeader: lk.DataStream_TextHeader()),
      ),
      EncryptionType.kNone,
    );
    await pumpEventQueue();
    expect(heard, 0);
    expect(await streams.debugOpenStreamCount(), 0);
    await streams.closeStreamsFrom('someone');
    await streams.reset();
    await expectLater(streams.sendText('hello', null), throwsA(anything));
    await streams.dispose();
    await room.dispose();
  });
}
