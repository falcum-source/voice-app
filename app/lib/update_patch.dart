// Android: most of a new APK is already on the phone. It's a ZIP file, and the voice library, Flutter's engine, the
// fonts and the sounds have the same bytes in it from one build to the next, so only the rest is fetched and those are
// copied from the installed APK.
// The new file is put together from its first byte to its last. Whenever this can't go on, what there is by then is the
// beginning of the file, and the ordinary download (updater_install_io.dart) fetches what's missing. It also checks the
// whole file's fingerprint: a wrong copy costs a second download, never a wrong app.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// This file can't be put together from the installed one (or its server only sends whole files).
class CannotPatch implements Exception {
  const CannotPatch(this.why);
  final String why;
  @override
  String toString() => 'Cannot use the installed app: $why';
}

/// An entry in a ZIP file's directory. [offset]: of its local header, which its [packed] bytes of data follow.
/// [about]: what the directory says about it and the header says again: its time, checksum, sizes and so on.
typedef _Entry = ({String name, String about, int flags, int packed, int offset});

/// Bytes [start] to [end] of the new file: copied from [from] on in the installed one, or fetched when that's null.
/// [header]: where the local header begins that is fetched for the entry whose data is copied next.
typedef _Piece = ({int start, int end, int? from, int? header});

class ApkPatch {
  ApkPatch(this._installed, this._url, this._client);
  final File _installed;
  final http.Client _client;
  Uri _url;
  int? _size;
  Uint8List _tail = Uint8List(0);
  List<_Piece>? _pieces;

  // The directory of our APK takes 40 KB.
  static const _tailSize = 256 * 1024;
  // Less in one go isn't worth asking for what's before and after it apart: each time costs a moment.
  static const _worthAsking = 64 * 1024;

  /// Hands [add] the new file's bytes from [have] on, in order, with the size of all of it. Calling it again after a
  /// lost connection goes on.
  Future<void> addTo(int have, Future<void> Function(List<int> bytes, int size) add) async {
    final pieces = _pieces ??= await _plan();
    final size = _size!;
    if (have > size) throw const CannotPatch('there is more of it than there should be');
    RandomAccessFile? installed;
    try {
      for (final piece in pieces) {
        if (piece.end <= have) continue;
        final start = math.max(piece.start, have);
        if (piece.from case final from?) {
          final file = installed ??= await _reading<RandomAccessFile>(_installed.open);
          await _reading(() => file.setPosition(from + start - piece.start));
          for (var at = start; at < piece.end;) {
            final bytes = await _reading(() => file.read(math.min(piece.end - at, 256 * 1024)));
            if (bytes.isEmpty) throw const CannotPatch('the installed app ends too soon');
            await add(bytes, size);
            at += bytes.length;
          }
        } else {
          await _fetch(piece, start, size, add);
        }
      }
    } finally {
      await installed?.close();
    }
  }

  Future<void> _fetch(_Piece piece, int start, int size, Future<void> Function(List<int>, int) add) async {
    final header = BytesBuilder(copy: false);
    var at = start;
    Future<void> take(List<int> bytes) async {
      if (piece.header case final from? when at + bytes.length > from) header.add(bytes.sublist(math.max(0, from - at)));
      await add(bytes, size);
      at += bytes.length;
    }

    final tail = size - _tail.length;
    final end = math.min(piece.end, tail);
    if (at < end) {
      final response = await _ask(at, end - 1);
      await for (final bytes in response.stream.timeout(const Duration(seconds: 30))) {
        if (at + bytes.length > end) throw const CannotPatch('the server sent too much');
        await take(bytes);
      }
      if (at < end) throw const HttpException('Connection closed while receiving data');
    }
    if (at < piece.end) await take(_tail.sublist(at - tail, piece.end - tail));
    // What's copied next has to begin right after this header. Its place was worked out from the entry after it.
    if (piece.header case final from? when start <= from) {
      final bytes = header.takeBytes();
      final data = ByteData.sublistView(bytes);
      if (bytes.length < 30 ||
          data.getUint32(0, Endian.little) != 0x04034b50 ||
          30 + data.getUint16(26, Endian.little) + data.getUint16(28, Endian.little) != bytes.length) {
        throw const CannotPatch('the entries are not next to each other');
      }
    }
  }

  /// Bytes [start] to [last] of the new file. GitHub sends each request on to another address: only the first one.
  Future<http.StreamedResponse> _ask(int start, int last) async {
    final request = http.Request('GET', _url)
      ..headers.addAll({'range': 'bytes=$start-$last', 'accept-encoding': 'identity'});
    final response = await _client.send(request).timeout(const Duration(seconds: 20));
    final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(response.headers['content-range']?.trim() ?? '');
    final size = int.tryParse(range?[3] ?? '');
    if (response.statusCode != 206 || range?[1] != '$start' || range?[2] != '$last' || size != (_size ?? size)) {
      response.stream.listen(null).cancel().ignore();
      throw CannotPatch('the server answered ${response.statusCode}');
    }
    _size = size;
    if (response case http.BaseResponseWithUrl(:final url)) _url = _url.resolveUri(url);
    return response;
  }

  Future<List<_Piece>> _plan() async {
    await (await _ask(0, 0)).stream.drain<void>().timeout(const Duration(seconds: 20)); // how big it is, and where
    final size = _size!;
    final tail = await (await _ask(math.max(0, size - _tailSize), size - 1))
        .stream
        .timeout(const Duration(seconds: 30))
        .fold(BytesBuilder(copy: false), (all, bytes) => all..add(bytes));
    if (tail.length != math.min(size, _tailSize)) throw const HttpException('Connection closed while receiving data');
    _tail = tail.takeBytes();
    final entries = _entries(_tail, size)..sort((a, b) => a.offset - b.offset);
    final file = await _reading(_installed.open);
    try {
      return await _reading(() => _compare(entries, size, file));
    } finally {
      await file.close();
    }
  }

  Future<List<_Piece>> _compare(List<_Entry> entries, int size, RandomAccessFile installed) async {
    final installedSize = await installed.length();
    await installed.setPosition(math.max(0, installedSize - _tailSize));
    final had = {
      for (final entry in _entries(await installed.read(_tailSize), installedSize)) entry.name: entry,
    };
    final copies = <_Piece>[];
    // The last entry is always fetched: the signature comes after it, not another entry.
    for (var i = 0; i + 1 < entries.length; i++) {
      final entry = entries[i];
      final same = had[entry.name];
      if (same == null || entry.about != same.about || entry.flags & 8 != 0) continue;
      final end = entries[i + 1].offset;
      final start = end - entry.packed;
      // Room for its header, which is never longer than this.
      if (start < entry.offset + 30 || start - entry.offset > 30 + 2 * 0xffff) continue;
      await installed.setPosition(same.offset);
      final header = await installed.read(30);
      if (header.length < 30) continue;
      final data = ByteData.sublistView(header);
      if (data.getUint32(0, Endian.little) != 0x04034b50) continue;
      final from = same.offset + 30 + data.getUint16(26, Endian.little) + data.getUint16(28, Endian.little);
      if (from + same.packed > installedSize) continue;
      final last = copies.lastOrNull;
      // Aligned another way, its header is another one. Otherwise that's copied too, unless it's fetched along with
      // what's before it anyway.
      if (entry.offset != (last?.end ?? 0) || start - entry.offset != from - same.offset) {
        copies.add((start: start, end: end, from: from, header: entry.offset));
      } else if (last != null && last.from! + last.end - last.start == same.offset) {
        copies.last = (start: last.start, end: end, from: last.from, header: last.header);
      } else {
        copies.add((start: entry.offset, end: end, from: same.offset, header: null));
      }
    }
    final pieces = <_Piece>[];
    var done = 0;
    for (var i = 0, next = 0; i < copies.length; i = next) {
      next = i + 1;
      while (next < copies.length && copies[next].start == copies[next - 1].end) {
        next++;
      }
      final (:start, end: _, from: _, :header) = copies[i];
      final end = copies[next - 1].end;
      if (end - start < _worthAsking) continue;
      if (start > done) pieces.add((start: done, end: start, from: null, header: header));
      pieces.addAll(copies.getRange(i, next));
      done = end;
    }
    if (pieces.isEmpty) throw const CannotPatch('nothing in it is the same');
    return pieces..add((start: done, end: size, from: null, header: null));
  }

  /// The ZIP directory in [tail], the end of a file of [size] bytes.
  static List<_Entry> _entries(Uint8List tail, int size) {
    const no = CannotPatch('not a ZIP file as ours are');
    final data = ByteData.sublistView(tail);
    int u16(int at) => data.getUint16(at, Endian.little);
    int u32(int at) => data.getUint32(at, Endian.little);
    final before = size - tail.length;
    for (var at = tail.length - 22; at >= 0; at--) {
      if (u32(at) != 0x06054b50 || at + 22 + u16(at + 20) != tail.length) continue;
      final count = u16(at + 10), length = u32(at + 12), offset = u32(at + 16);
      // ZIP64 has another record in between and these filled with ones.
      if (count == 0xffff || offset < before || offset + length != before + at) throw no;
      final entries = <_Entry>[];
      var entry = offset - before;
      for (var i = 0; i < count; i++) {
        if (entry + 46 > at || u32(entry) != 0x02014b50) throw no;
        final name = entry + 46, nameLength = u16(entry + 28);
        final next = name + nameLength + u16(entry + 30) + u16(entry + 32);
        if (next > at) throw no;
        entries.add((
          name: String.fromCharCodes(tail, name, name + nameLength),
          about: String.fromCharCodes(tail, entry + 6, entry + 28),
          flags: u16(entry + 8),
          packed: u32(entry + 20),
          offset: u32(entry + 42),
        ));
        if (entries.last.offset >= offset) throw no;
        entry = next;
      }
      return entries;
    }
    throw no;
  }

  /// Trouble with the installed APK is no trouble with the download.
  static Future<T> _reading<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on FileSystemException catch (e) {
      throw CannotPatch(e.message);
    }
  }
}
