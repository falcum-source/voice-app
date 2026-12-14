import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:destinova/upload_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  final body = Uint8List.fromList(List.generate(25000, (i) => i % 251));
  Future<http.Response> send(
    UploadRequest request,
    Future<http.Response> Function(String?) finish, {
    bool Function()? active,
    UploadSessions? sessions,
  }) => (sessions ?? UploadSessions()).send(
    body: body,
    base: 'https://test.invalid',
    path: '/api/channels/test/files',
    authorization: 'Bearer a',
    small: true,
    request: request,
    finish: finish,
    current: active ?? () => true,
  );
  http.Response opened(String id, int offset, String proof) => http.Response(
    jsonEncode({'id': id, 'offset': offset, 'proof': proof, 'piece': 8000}),
    200,
  );

  test('validates the prefix and retries only a failed chunk', () async {
    final proof = sha256.convert([
      ...sha256.convert(body.sublist(0, 8000)).bytes,
      ...sha256.convert(body.sublist(8000, 16000)).bytes,
    ]).toString();
    var finishes = 0;
    final offsets = <int>[];
    await send(
      (method, target, headers, data) async {
        expect(headers['authorization'], 'Bearer a');
        if (method == 'POST') return opened('a', 16000, proof);
        final at = int.parse(target.queryParameters['at']!);
        offsets.add(at);
        if (at == 24000 && offsets.length == 2) {
          throw http.ClientException('offline');
        }
        expect(data, body.sublist(at, at + data.length));
        return http.Response('{}', 200);
      },
      (id) async {
        expect(id, 'a');
        finishes++;
        return http.Response('{}', 200);
      },
    );
    expect(offsets, [16000, 24000, 24000]);
    expect(finishes, 1);
  });

  test(
    'a different middle block cannot resume a matching header and trailer',
    () async {
      final changed = Uint8List.fromList(body)..[10000] ^= 1;
      const path = '/api/channels/test/files';
      expect(uploadHint(changed, path), uploadHint(body, path));
      final proof = await prefixProof(changed, 8000, 16000);
      final hints = <String>{};
      final offsets = <int>[];
      await send(
        (method, target, headers, data) async {
          if (method == 'POST') {
            hints.add(jsonDecode(utf8.decode(data))['resume'] as String);
            return hints.length == 1
                ? opened('old', 16000, proof)
                : opened('new', 0, '');
          }
          expect(target.path, endsWith('/new'));
          offsets.add(int.parse(target.queryParameters['at']!));
          return http.Response('{}', 200);
        },
        (id) async {
          expect(id, 'new');
          return http.Response('{}', 200);
        },
      );
      expect(offsets, [0, 8000, 16000, 24000]);
    },
  );

  test(
    'changing accounts cancels an upload before any more bytes leave',
    () async {
      var active = true;
      await expectLater(
        send(
          (method, target, headers, data) async {
            expect(method, 'POST');
            active = false;
            return opened('old', 0, '');
          },
          (_) async => fail('should not replay'),
          active: () => active,
        ),
        throwsStateError,
      );
    },
  );

  test('authorization failures and ambiguous final responses are never auto-replayed', () async {
    final denied = await send(
      (_, _, _, _) async => http.Response('{}', 403),
      (_) async => fail('unexpected replay'),
    );
    expect(denied.statusCode, 403);
    var finishes = 0;
    await expectLater(
      send(
        (method, _, _, _) async =>
            method == 'POST' ? opened('a', 0, '') : http.Response('{}', 200),
        (_) async {
          finishes++;
          throw http.ClientException('lost response');
        },
      ),
      throwsA(isA<http.ClientException>()),
    );
    expect(finishes, 1);
  });
}
