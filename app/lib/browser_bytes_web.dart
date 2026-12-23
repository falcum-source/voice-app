import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

/// A request as http's own browser client makes it, but its bytes go to the browser, and its answer's stay there, as
/// they are. It's ended when it takes longer than [timeout].
Future<http.Response> fetchBytes(String method, Uri uri, Map<String, String> headers, Uint8List? body, Duration timeout) {
  final abort = web.AbortController();
  return () async {
    try {
      final sent = web.Headers();
      headers.forEach((name, value) => sent.append(name, value));
      final response = await web.window
          .fetch(
            '$uri'.toJS,
            web.RequestInit(
              method: method,
              // A view of a list that's the browser's own isn't copied.
              body: body == null || body.isEmpty ? null : body.toJS,
              headers: sent,
              credentials: 'same-origin',
              redirect: 'follow',
              signal: abort.signal,
            ),
          )
          .toDart;
      final received = <String, String>{};
      (response.headers as _Headers).forEach(
        (String value, String name, [JSAny? _]) {
          received[name.toLowerCase()] = value;
        }.toJS,
      );
      return http.Response.bytes(
        (await response.arrayBuffer().toDart).toDart.asUint8List(),
        response.status,
        headers: received,
        reasonPhrase: response.statusText,
      );
    } catch (e) {
      // What http's client gives for a connection that failed: uploads go on after one.
      throw http.ClientException('$e', uri);
    }
  }().timeout(
    timeout,
    onTimeout: () {
      abort.abort();
      throw TimeoutException('No answer in time', timeout);
    },
  );
}

extension type _Headers._(JSObject _) implements JSObject {
  external void forEach(JSFunction each);
}

/// The browser's own encryption; it only has it on a secure page.
web.SubtleCrypto? get _crypto {
  if (!web.window.isSecureContext) return null;
  final crypto = web.window.crypto.subtle;
  return crypto.isUndefinedOrNull ? null : crypto;
}

Future<web.CryptoKey> _key(web.SubtleCrypto crypto, List<int> key, String use) => crypto
    .importKey('raw', Uint8List.fromList(key).toJS, 'AES-GCM'.toJS, false, [use.toJS].toJS)
    .toDart;

_AesGcm _aes(List<int> aad, Uint8List nonce) =>
    _AesGcm(name: 'AES-GCM', iv: nonce.toJS, additionalData: Uint8List.fromList(aad).toJS, tagLength: 128);

extension type _AesGcm._(JSObject _) implements JSObject {
  external factory _AesGcm({String name, JSUint8Array iv, JSUint8Array additionalData, int tagLength});
}

/// [bytes] scrambled with AES-256-GCM: [nonce], what comes out and its tag. Null when the browser can't.
Future<Uint8List?> sealInBrowser(List<int> key, List<int> aad, List<int> nonce, Uint8List bytes) async {
  try {
    final crypto = _crypto;
    if (crypto == null) return null;
    final iv = Uint8List.fromList(nonce);
    final sealed = await crypto.encrypt(_aes(aad, iv), await _key(crypto, key, 'encrypt'), bytes.toJS).toDart;
    final packet = JSUint8Array.withLength(bytes.length + 28);
    (packet as _Bytes)
      ..set(iv.toJS)
      ..set(JSUint8Array(sealed as JSArrayBuffer), 12);
    return packet.toDart;
  } catch (_) {
    return null;
  }
}

extension type _Bytes._(JSObject _) implements JSObject {
  external void set(JSUint8Array bytes, [int at]);
}

/// [packet] (from [sealInBrowser], or an app) opened; its bytes are null when it isn't what was sent, or for another
/// key. Not done when the browser can't.
Future<({bool done, Uint8List? bytes})> openInBrowser(List<int> key, List<int> aad, Uint8List packet) async {
  final crypto = _crypto;
  if (crypto == null) return (done: false, bytes: null);
  try {
    final plain = await crypto
        .decrypt(
          _aes(aad, Uint8List.fromList(Uint8List.sublistView(packet, 0, 12))),
          await _key(crypto, key, 'decrypt'),
          Uint8List.sublistView(packet, 12).toJS,
        )
        .toDart;
    return (done: true, bytes: (plain as JSArrayBuffer).toDart.asUint8List());
  } catch (_) {
    return (done: true, bytes: null);
  }
}
