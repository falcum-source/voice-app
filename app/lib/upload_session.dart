import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// A cheap lookup hint only. The prefix proof below must match before
/// skipping any bytes. DM bytes arrive here already encrypted.
String uploadHint(Uint8List body, String path) {
  final sample = math.min(body.length, _sample);
  return _hint(
    path,
    body.length,
    Uint8List.sublistView(body, 0, sample),
    Uint8List.sublistView(body, body.length - sample),
  );
}

const _sample = 8192;
String _hint(String path, int length, Uint8List head, Uint8List tail) =>
    sha256.convert([...utf8.encode('$path:$length:'), ...head, ...tail]).toString();

/// Reads part of what goes up: from bytes in memory, or a piece at a time from a file.
typedef UploadRead = Future<Uint8List> Function(int from, int to);

String _randomKey() {
  final random = math.Random.secure();
  return sha256
      .convert(List.generate(32, (_) => random.nextInt(256)))
      .toString();
}

Uint8List _hashPieces((Uint8List, int) args) {
  final (body, piece) = args;
  final hashes = BytesBuilder();
  for (var at = 0; at < body.length; at += piece) {
    final bytes = Uint8List.sublistView(
      body,
      at,
      math.min(at + piece, body.length),
    );
    hashes.add(sha256.convert(bytes).bytes);
  }
  return hashes.takeBytes();
}

Future<String> prefixProof(Uint8List body, int piece, int offset) =>
    _proof((from, to) async => Uint8List.sublistView(body, from, to), piece, offset);

Future<String> _proof(UploadRead read, int piece, int offset) async {
  final hashes = BytesBuilder(copy: false);
  final stride = kIsWeb ? piece : ((4 << 20) ~/ piece) * piece;
  for (int at = 0; at < offset; at += stride) {
    final end = math.min(offset, at + stride);
    if (kIsWeb || offset <= 128 << 10) {
      hashes.add(_hashPieces((await read(at, end), piece)));
      if (end < offset) await Future<void>.delayed(Duration.zero);
    } else {
      // Copy one batch only. A view would transfer the entire backing video.
      final batch = await read(at, end);
      final own = batch.lengthInBytes == batch.buffer.lengthInBytes;
      hashes.add(await compute(_hashPieces, (own ? batch : Uint8List.fromList(batch), piece)));
    }
  }
  return sha256.convert(hashes.takeBytes()).toString();
}

typedef UploadRequest = Future<http.Response> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  Uint8List body,
);

/// One active uploader per fingerprint. A second intentional send of the same
/// file needs its own single-use attachment id, never another message's id.
class UploadSessions {
  final _active = <String>{};

  /// Sends [body], or the [length] bytes that [read] gives.
  Future<http.Response> send({
    Uint8List? body,
    int? length,
    UploadRead? read,
    required String base,
    required String path,
    required String authorization,
    required bool small,
    required UploadRequest request,
    required Future<http.Response> Function(String? id) finish,
    required bool Function() current,
  }) async {
    final all = body?.length ?? length!;
    final part = read ?? (int from, int to) async => Uint8List.sublistView(body!, from, to);
    final sample = math.min(all, _sample);
    final key = _hint(path, all, await part(0, sample), await part(all - sample, all));
    final first = _active.add(key);
    final auth = {'authorization': authorization};
    final size = small ? 8000 : 512 << 10;
    void check() {
      if (!current()) throw StateError('Upload session changed');
    }

    Future<http.Response> transfer(
      String method,
      Uri target,
      String type,
      Uint8List bytes,
    ) async {
      for (var attempt = 0; ; attempt++) {
        check();
        try {
          final result = await request(method, target, {
            ...auth,
            'content-type': type,
          }, bytes);
          if (attempt >= 3 ||
              ![408, 502, 503, 504].contains(result.statusCode)) {
            return result;
          }
        } on TimeoutException {
          if (attempt >= 3) rethrow;
        } on http.ClientException {
          if (attempt >= 3) rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 350 << attempt));
      }
    }

    try {
      Future<http.Response> begin(String resume) => transfer(
        'POST',
        Uri.parse('$base/api/uploads'),
        'application/json',
        utf8.encode(
          jsonEncode({'size': all, 'resume': resume, 'piece': size}),
        ),
      );
      var start = await begin(first ? key : _randomKey());
      check();
      if (start.statusCode == 404) return await finish(null);
      if (start.statusCode >= 400) return start;
      final data = jsonDecode(start.body) as Map<String, dynamic>;
      var id = data['id'] as String;
      // Original servers only support up to 64 KiB, with no offset.
      final piece = math.min(size, data['piece'] as int? ?? (64 << 10));
      var next = data['offset'] as int? ?? 0;
      if (piece < 8000 ||
          next < 0 ||
          next > all ||
          (next != all && next % piece != 0)) {
        throw const FormatException('Invalid upload position');
      }
      if (next > 0 && data['proof'] != await _proof(part, piece, next)) {
        // A different file can have the same size, header and trailer.
        // Leave that upload available for its owner and start a fresh one.
        start = await begin(_randomKey());
        if (start.statusCode >= 400) return start;
        final fresh = jsonDecode(start.body) as Map<String, dynamic>;
        if (fresh['offset'] != 0 || fresh['piece'] != piece) {
          throw const FormatException('Invalid upload restart');
        }
        id = fresh['id'] as String;
        next = 0;
      }
      http.Response? failure;
      var stopped = false;
      Future<void> worker() async {
        try {
          while (!stopped && next < all) {
            final at = next, end = math.min(at + piece, all);
            next = end;
            final sent = await transfer(
              'PUT',
              Uri.parse('$base/api/uploads/${Uri.encodeComponent(id)}?at=$at'),
              'application/octet-stream',
              await part(at, end),
            );
            if (sent.statusCode >= 400) {
              failure ??= sent;
              stopped = true;
            }
          }
        } catch (_) {
          stopped = true;
          rethrow;
        }
      }

      await Future.wait([for (var i = 0; i < (small ? 6 : 3); i++) worker()]);
      if (failure != null) return failure!;
      check();
      // Replay is a mutation. Never retry this request automatically.
      return await finish(id);
    } finally {
      if (first) _active.remove(key);
    }
  }
}
