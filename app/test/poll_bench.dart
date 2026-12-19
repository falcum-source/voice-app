// Run with flutter test --no-pub test/poll_bench.dart, also with --platform chrome.
// In-process HTTP only. Keep response generation and assertions out of the samples.
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const size = 3000;
  final people = [
    for (var i = 0; i < size; i++)
      {
        'id': '00000000-0000-0000-0000-${i.toString().padLeft(12, '0')}',
        'username': 'person$i#1234',
        'status': i.isEven ? 'offline' : 'online',
        if (i % 7 == 0) 'displayName': 'Player $i',
        'roleIds': ['team${i % 8}'],
      },
  ];
  final group = {
    'id': 'g',
    'name': 'Friends',
    'inviteCode': 'code',
    'members': people,
    'rooms': [
      {'id': 'r', 'name': 'Voice', 'inVoice': people.take(3).toList()},
    ],
    'channels': [
      {'id': 'c', 'name': 'Chat', 'unread': 1},
    ],
  };
  final inbox = {
    'dms': [
      for (var i = 1; i <= 200; i++)
        {
          'id': 'd$i',
          'kind': 'dm',
          'title': 'person$i',
          'ownerId': people.first['id'],
          'members': [people.first, people[i]],
          'channelId': 'c$i',
          'last': {'username': 'person$i#1234', if (i % 7 == 0) 'displayName': 'Player $i', 'text': 'hello', 'at': i},
        },
    ],
  };

  void measure(String name, Object body, Future<int> Function(Api) read, int expected, {bool conditional = true}) {
    test(name, () async {
      final api = Api('https://bench.invalid', token: 'test');
      final bytes = utf8.encode(jsonEncode(body));
      var transferred = 0;
      final client = MockClient((req) async {
        if (conditional && req.headers['if-none-match'] == '"v1"') {
          return http.Response('', 304);
        }
        transferred += bytes.length;
        return http.Response.bytes(bytes, 200, headers: {'content-type': 'application/json', 'etag': '"v1"'});
      });
      await http.runWithClient(() async {
        for (var i = 0; i < 6; i++) {
          expect(await read(api), expected);
        }
        transferred = 0;
        const batch = 5, samples = 21;
        final times = <int>[];
        for (var i = 0; i < samples; i++) {
          var count = 0;
          final watch = Stopwatch()..start();
          for (var j = 0; j < batch; j++) {
            count += await read(api);
          }
          times.add(watch.elapsedMicroseconds);
          expect(count, batch * expected);
        }
        times.sort();
        debugPrint(
          '$name — median ${times[10] / batch} µs, p90 ${times[18] / batch} µs, '
          '${transferred ~/ (batch * samples)} response bytes per refresh',
        );
      }, () => client);
    });
  }

  Future<int> getGroup(Api api) async => (await api.groupWhenChanged('g', '')).$1.members.length;
  final details = {'group': group, 'mark': '1'};
  measure('unchanged $size-member server', details, getGroup, size);
  measure('same server, full response', details, getGroup, size, conditional: false);
  measure('unchanged inbox', inbox, (api) async => (await api.dms()).$1.length, 200);
  measure(
    'unchanged friends',
    {'friends': people.take(500).toList()},
    (api) async => (await api.friends()).$1.friends.length,
    500,
  );
}
