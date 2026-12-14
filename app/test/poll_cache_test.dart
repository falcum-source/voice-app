import 'package:destinova/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('only an authenticated 304 can reuse the matching sidebar', () async {
    final api = Api('https://test.invalid', token: 'first');
    final validators = <String?>[];
    final client = MockClient((req) async {
      validators.add(req.headers['if-none-match']);
      if (validators.length == 2) return http.Response('', 304);
      if (validators.length == 3) return http.Response('{}', 403);
      return http.Response('{"groups":[{"id":"g","name":"room"}]}', 200, headers: {'etag': '"v1"'});
    });
    await http.runWithClient(() async {
      final original = await api.groups();
      final unchanged = await api.groups();
      expect(unchanged.$2, original.$2);
      expect(unchanged.$1.single.name, 'room');
      await expectLater(api.groups(), throwsA(isA<ApiException>()));
      api.token = 'second';
      await api.groups();
      api.baseUrl = 'https://other.invalid';
      await api.groups();
    }, () => client);
    expect(validators, [null, '"v1"', '"v1"', null, null]);
  });
}
