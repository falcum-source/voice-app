import 'dart:convert';

import 'package:destinova/pending_logout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('failed logout retries only against the original server without a bearer token', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final pending = PendingLogout(prefs);
    final requests = <http.Request>[];
    await http.runWithClient(
      () async {
        await pending.remember('https://original.test/app/', 'old secret');
        await tester.pump();
        expect(prefs.getKeys().single, isNot(contains('old secret')));
        await tester.pump(const Duration(minutes: 1));
        expect(prefs.getKeys(), isEmpty);
        expect(requests, hasLength(2));
      },
      () => MockClient((req) async {
        requests.add(req);
        return http.Response('', requests.length == 1 ? 503 : 204);
      }),
    );
    for (final req in requests) {
      expect(req.url.toString(), 'https://original.test/app/api/logout-pending');
      expect(req.headers.containsKey('authorization'), isFalse);
      expect(jsonDecode(req.body)['digest'], matches(RegExp(r'^[a-f0-9]{64}$')));
    }
  });
}
