import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('store proofs use separate routes and Apple must confirm this account', () async {
    final api = Api('https://shop.example.test', token: 'buyer');
    await http.runWithClient(
      () async {
        final response = await api.storePurchase('google-token', play: true, subscription: true);
        expect(response['shown'], true);
        await expectLater(api.storePurchase('apple-proof', play: false, subscription: false), throwsA(isA<ApiException>()));
      },
      () => MockClient((req) async {
        if (req.url.path == '/api/shop/play') {
          expect(jsonDecode(req.body), {'token': 'google-token', 'subscription': true});
          return http.Response('{"shown":true}', 200);
        }
        expect(req.url.path, '/api/shop/apple');
        expect(jsonDecode(req.body), {
          'transactions': ['apple-proof'],
        });
        return http.Response('{"recorded":false}', 200);
      }),
    );
  });

  test('PayPal checkout uses only the configured environment and hosted domain', () async {
    final api = Api('https://shop.example.test', token: 'buyer');
    var address = 'https://www.sandbox.paypal.com/checkoutnow?token=order';
    Future<Uri> checkout(bool test) => api.shopCheckout('membership', 399, paypal: true, paypalTest: test);
    await http.runWithClient(
      () async {
        expect((await checkout(true)).toString(), address);
        await expectLater(checkout(false), throwsFormatException);
        address = 'https://www.paypal.com/checkoutnow?token=order';
        expect((await checkout(false)).toString(), address);
        address = 'https://www.paypal.com.example.test/';
        await expectLater(checkout(false), throwsFormatException);
      },
      () => MockClient((req) async {
        expect(req.url.path, '/api/shop/paypal/checkout');
        return http.Response(jsonEncode({'url': address}), 200);
      }),
    );
  });

  test('checkout sends the displayed bundle and opens only hosted Stripe URLs', () async {
    final api = Api('https://shop.example.test', token: 'buyer');
    var address = 'https://checkout.stripe.com/c/pay/cs_test_example';
    Future<Uri> checkout() => api.shopCheckout('bundle', 299, item: 'casino', styles: ['dice', 'roulette']);
    await http.runWithClient(
      () async {
        expect((await checkout()).toString(), address);
        address = 'https://checkout.stripe.com.example.test/';
        await expectLater(checkout(), throwsFormatException);
        address = 'http://checkout.stripe.com/';
        await expectLater(checkout(), throwsFormatException);
      },
      () => MockClient((req) async {
        expect(req.method, 'POST');
        expect(req.url.path, '/api/shop/checkout');
        expect(jsonDecode(req.body), {
          'kind': 'bundle',
          'item': 'casino',
          'price': 299,
          'styles': ['dice', 'roulette'],
        });
        return http.Response(jsonEncode({'url': address}), 200);
      }),
    );
  });

  test('server addresses accept ports and base paths but reject broken or ambiguous URLs', () {
    expect(serverAddress(' Example.com:8443/voice/ '), 'https://example.com:8443/voice');
    expect(serverAddress('HTTP://localhost:8090/'), 'http://localhost:8090');
    expect(serverAddress('https://[::1]:8090'), 'https://[::1]:8090');
    for (final address in [
      '',
      'https://',
      'ftp://invalid.test',
      'no spaces',
      'user:pass@host.test',
      'host.test:99999',
      'https://host.test?code=value',
      'https://host.test#invite',
    ]) {
      expect(serverAddress(address), isNull, reason: address);
    }
  });

  test('a captive portal cannot make failed changes or password emails look successful', () async {
    final api = Api('https://example.com');
    await http.runWithClient(() async {
      final invalid = throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('server response')));
      await expectLater(api.forgotPassword('me@example.com'), invalid);
      await expectLater(api.setTyping('chat', true), invalid);
    }, () => MockClient((_) async => http.Response('<html>Log in here</html>', 200)));
  });

  test('a Wi-Fi sign-in or block page cannot expire the session or remove a chat', () async {
    final api = Api('https://wifi.invalid', token: 'saved');
    var signedOut = false;
    api.onSignedOut = () => signedOut = true;
    var status = 401;
    final failed = throwsA(isA<ApiException>()
        .having((e) => e.status, 'status', 0)
        .having((e) => e.connectionFailed, 'connection failed', isTrue));
    await http.runWithClient(() async {
      await expectLater(api.meAndAdmin(), failed);
      await expectLater(api.groups(), failed);
      expect(signedOut, isFalse);
      for (status in [403, 404, 407, 511]) {
        await expectLater(api.messages('team'), failed);
      }
    }, () => MockClient((_) async => http.Response('<html>Wi-Fi sign-in</html>', status)));
  });

  test('a real session refusal still signs out the current account', () async {
    final api = Api('https://wifi.invalid', token: 'saved');
    var signedOut = false;
    api.onSignedOut = () => signedOut = true;
    await http.runWithClient(() async {
      final expired = throwsA(isA<ApiException>().having((e) => e.status, 'status', 401));
      await expectLater(api.meAndAdmin(), expired);
      expect(signedOut, isFalse, reason: 'startup handles its own refusal');
      await expectLater(api.groups(), expired);
      expect(signedOut, isTrue);
    }, () => MockClient((_) async => http.Response('{"error":"Please sign in again."}', 401)));
  });

  test('an incomplete login response is reported as an API error', () async {
    final api = Api('https://example.com');
    await http.runWithClient(() async {
      await expectLater(api.signIn('me', 'password'), throwsA(isA<ApiException>()));
    }, () => MockClient((_) async => http.Response('{"ok":true}', 200)));
  });

  for (final when in ['probe', 'start', 'pieces']) {
    test('account change during upload ($when) stops remaining pieces and the final post', () async {
      final api = Api('https://$when.example.test', token: 'old');
      final paused = Completer<void>();
      final resumed = Completer<void>();
      final uploads = <String>[];
      Future<void> waitAt(String step) async {
        if (when != step) return;
        if (!paused.isCompleted) paused.complete();
        await resumed.future;
      }

      await http.runWithClient(
        () async {
          final sending = api.setAvatar(Uint8List(96000), 'image/png');
          await paused.future;
          final before = uploads.length;
          api.token = 'new';
          resumed.complete();
          await expectLater(sending, throwsA(isA<ApiException>()));
          expect(uploads.length, before);
          expect(uploads.where((s) => s.contains('new')), isEmpty);
        },
        () => MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/probe') {
            if (request.headers['range'] == null) throw http.ClientException('Stalled download.');
            await waitAt('probe');
            return http.Response('piece', 206);
          }
          uploads.add('${request.method} $path ${request.headers['authorization']}');
          if (path == '/api/uploads') {
            await waitAt('start');
            return http.Response('{"id":"id"}', 200);
          }
          if (path == '/api/uploads/id') await waitAt('pieces');
          return http.Response('{}', 200);
        }),
      );
    });
  }

  test('a transfer keeps authentication and reassembles the final short piece on a limited network', () async {
    final api = Api('https://limited.example.test/path', token: 'account');
    final bytes = Uint8List.fromList(List.generate(58237, (i) => i % 251));
    final uploaded = Uint8List(bytes.length);
    final requests = <http.Request>[];
    await http.runWithClient(
      () async {
        await api.setAvatar(bytes, 'image/png');
        expect(uploaded, bytes);
        expect(requests.last.headers['x-upload'], 'transfer');
        expect(requests.last.bodyBytes, isEmpty);
        expect(await api.attachment('photo'), bytes);
        for (final request in requests) {
          expect(request.headers['authorization'], 'Bearer account');
          expect(request.url.path, startsWith('/path/api/'));
        }
      },
      () => MockClient((request) async {
        if (request.url.path == '/path/api/probe') {
          if (request.headers['range'] == null) throw http.ClientException('Stalled download.');
          return http.Response('piece', 206);
        }
        requests.add(request);
        if (request.method == 'GET') {
          final range = request.headers['range']!.substring(6).split('-');
          final start = int.parse(range.first), end = int.parse(range.last) + 1;
          return http.Response.bytes(
            bytes.sublist(start, end),
            206,
            headers: {'content-range': 'bytes $start-${end - 1}/${bytes.length}', 'etag': '"v1"'},
          );
        }
        if (request.url.path.endsWith('/uploads')) return http.Response('{"id":"transfer"}', 200);
        if (request.url.path.endsWith('/transfer')) {
          final start = int.parse(request.url.queryParameters['at']!);
          uploaded.setRange(start, start + request.bodyBytes.length, request.bodyBytes);
        }
        return http.Response('{}', 200);
      }),
    );
  });

  test('a broken partial response cannot produce a corrupt download', () async {
    final api = Api('https://partials.example.test', token: 'account');
    await http.runWithClient(
      () async {
        await expectLater(api.attachment('photo'), throwsA(isA<ApiException>()));
      },
      () => MockClient((request) async {
        if (request.url.path == '/api/probe') {
          if (request.headers['range'] == null) throw http.ClientException('Stalled download.');
          return http.Response('piece', 206);
        }
        // A stale proxy returns the right number of bytes, but an earlier range for the second half.
        return http.Response.bytes(Uint8List(8000), 206, headers: {'content-range': 'bytes 0-7999/16000'});
      }),
    );
  });

  test('stale requests cannot deliver data or expire the next account', () async {
    final api = Api('https://example.com', token: 'first');
    var signedOut = false;
    api.onSignedOut = () => signedOut = true;
    for (final status in [200, 401]) {
      final result = Completer<http.Response>();
      await http.runWithClient(() async {
        final response = api.groups();
        api.token = 'next-$status';
        result.complete(http.Response('{"groups":[]}', status));
        await expectLater(response, throwsA(isA<ApiException>()));
        expect(signedOut, isFalse);
      }, () => MockClient((_) => result.future));
    }
  });

  test('a lost voice message to the server passes quietly where nobody waits for its answer', () async {
    final api = Api('https://test.invalid', token: 'test');
    for (final request in [
      () => api.droppedVoice('room', call: false),
      () => api.stayInVoice('room'),
      () => api.voiceState('room', micOff: true, deafened: false),
      () => api.reportPicture('report', Uint8List(1)),
    ]) {
      // As state.dart does it. This used to fail with 'Invalid argument(s) (onError)', and what came after it (your DMs
      // and the server loaded again when you leave a room) was skipped.
      await http.runWithClient(
        () => request().catchError((Object _) {}),
        () => MockClient((_) async => http.Response('{"error":"no"}', 400)),
      );
    }
  });
}
