@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/system_client_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

void main() {
  // Exercise the real network libraries, including WinHTTP on the Windows runner.
  // Local fixture only. No account data, certificates or connection to a deployed site needed.
  for (final (label, client) in [('Dart', IOClient.new), if (Platform.isWindows) ('WinHTTP', systemClient!)]) {
    test('$label sends account requests and reads a signed-in reply over loopback', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      const session = {
        'token': 'session',
        'user': {'id': 'example', 'username': 'player'},
      };
      const password = 'Test-🌲-local';
      final paths = <String>[];
      server.listen((request) async {
        final path = request.uri.path;
        paths.add(path);
        final body = await utf8.decoder.bind(request).join();
        if (request.method == 'POST') {
          expect(request.headers.contentType?.mimeType, 'application/json');
          final fields = jsonDecode(body) as Map;
          if (path == '/api/signup/verify') {
            expect(fields['code'], '123456');
          } else {
            expect(fields['password'], password);
          }
        }
        if (path == '/api/me') expect(request.headers.value('authorization'), 'Bearer session');
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(switch (path) {
            '/api/health' => {'ok': true, 'guests': false},
            '/api/signup' => {'verify': true},
            '/api/signup/verify' || '/api/login' || '/api/me' => session,
            _ => throw StateError(path),
          }),
        );
        await request.response.close();
      });
      await http.runWithClient(() async {
        final api = Api('http://127.0.0.1:${server.port}');
        expect(await api.guestsAllowed(), false);
        expect(await api.signUp('player@example.com', 'player', password), isNull);
        expect((await api.verifySignUp('player@example.com', '123456')).$2.id, 'example');
        api.token = (await api.signIn('player', password)).$1;
        expect((await api.meAndAdmin()).$1.id, 'example');
        expect(paths, ['/api/health', '/api/signup', '/api/signup/verify', '/api/login', '/api/me']);
      }, client);
    });
  }
}
