import 'dart:typed_data';

import 'package:http/http.dart' as http;

Future<http.Response> fetchBytes(String method, Uri uri, Map<String, String> headers, Uint8List? body, Duration timeout) =>
    throw UnsupportedError('Only in a browser');
Future<Uint8List?> sealInBrowser(List<int> key, List<int> aad, List<int> nonce, Uint8List bytes) async => null;
Future<({bool done, Uint8List? bytes})> openInBrowser(List<int> key, List<int> aad, Uint8List packet) async =>
    (done: false, bytes: null);
