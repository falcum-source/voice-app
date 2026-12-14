import 'dart:typed_data';

import 'package:destinova/phone_link_packets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'fragmented and combined messages preserve payloads and empty heartbeats',
    () {
      final bytes = Uint8List.fromList([
        99,
        3,
        0,
        0,
        0,
        2,
        123,
        125,
        4,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        3,
        255,
        7,
        9,
        2,
        0,
        0,
        0,
        1,
        5,
        4,
        0,
        0,
        0,
        0,
        99,
      ]);
      for (var step = 1; step <= bytes.length; step++) {
        final results = <List<int>>[];
        final reader = LinkPackets(
          (type, body) => results.add([type, ...body]),
        );
        for (var i = 1; i < bytes.length - 1; i += step) {
          expect(
            reader.add(
              Uint8List.sublistView(
                bytes,
                i,
                (i + step).clamp(1, bytes.length - 1),
              ),
            ),
            isTrue,
          );
        }
        expect(results, [
          [3, 123, 125],
          [4],
          [1, 255, 7, 9],
          [2, 5],
          [4],
        ]);
      }
    },
  );

  test(
    'large fragmented pictures own their final storage across later packets',
    () {
      final received = <Uint8List>[];
      final reader = LinkPackets((_, body) => received.add(body));
      final chunk = Uint8List(65536);
      for (var p = 1; p <= 2; p++) {
        expect(reader.add(Uint8List.fromList([1, 0, 10, 0, 1])), isTrue);
        for (var i = 0; i < 10; i++) {
          reader.add(chunk);
        }
        expect(received.length, p - 1);
        reader.add(Uint8List.fromList([p]));
      }
      expect(received.map((m) => m.last), [1, 2]);
      expect(received.first.length, 655361);
      expect(received.first.buffer.lengthInBytes, received.first.length);
    },
  );

  test('rejects oversized payloads as soon as the length arrives', () {
    final reader = LinkPackets((_, _) => fail('unexpected body'));
    expect(reader.add(Uint8List.fromList([1, 1, 0, 0])), isTrue);
    expect(reader.add(Uint8List.fromList([1])), isFalse);
  });
}
