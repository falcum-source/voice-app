import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:destinova/updater_install_io.dart' show clearFor, downloadTo;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Bytes that look like nothing else, the same for the same [seed].
Uint8List _bytes(int seed, int length) {
  final random = math.Random(seed);
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

int _crc(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}

typedef _File = ({
  String name,
  Uint8List data,
  int padding, // in its local header, as an APK's entries are aligned
  int gap, // behind its data, where ours have nothing
  bool streamed, // its sizes come after the data
  int? crc, // another checksum than its own
});

_File _file(String name, Uint8List data, {int padding = 0, int gap = 0, bool streamed = false, int? crc}) =>
    (name: name, data: data, padding: padding, gap: gap, streamed: streamed, crc: crc);

/// An APK: a ZIP file with its signature between the last entry and the directory.
Uint8List _apk(List<_File> files, {int signature = 5000, String comment = ''}) {
  final out = BytesBuilder(), directory = BytesBuilder();
  List<int> u16(int n) => [n & 255, n >> 8 & 255];
  List<int> u32(int n) => [...u16(n & 0xffff), ...u16(n >> 16)];
  for (final file in files) {
    final offset = out.length, crc = file.crc ?? _crc(file.data), size = file.data.length;
    final about = [...u16(file.streamed ? 8 : 0), ...u16(0), ...u32(0x2f0000)];
    out
      ..add([...u32(0x04034b50), ...u16(20), ...about])
      ..add(file.streamed ? List.filled(12, 0) : [...u32(crc), ...u32(size), ...u32(size)])
      ..add([...u16(file.name.length), ...u16(file.padding), ...file.name.codeUnits, ...List.filled(file.padding, 0)])
      ..add(file.data);
    if (file.streamed) out.add([...u32(0x08074b50), ...u32(crc), ...u32(size), ...u32(size)]);
    out.add(List.filled(file.gap, 0));
    directory
      ..add([...u32(0x02014b50), ...u16(20), ...u16(20), ...about, ...u32(crc), ...u32(size), ...u32(size)])
      ..add([...u16(file.name.length), ...List.filled(12, 0), ...u32(offset), ...file.name.codeUnits]);
  }
  out.add(_bytes(signature, signature));
  final at = out.length;
  out
    ..add(directory.toBytes())
    ..add([...u32(0x06054b50), ...u16(0), ...u16(0), ...u16(files.length), ...u16(files.length)])
    ..add([...u32(directory.length), ...u32(at), ...u16(comment.length), ...comment.codeUnits]);
  return out.toBytes();
}

/// Sends [file], or only what was asked of it with [ranges]. [cut]: closes the connection after so much of an answer.
class _Site {
  _Site(this.file, {this.ranges = true, this.cut});
  final Uint8List file;
  bool ranges;
  int? cut;
  final asked = <String>[];
  int sent = 0;

  Future<http.StreamedResponse> answer(http.BaseRequest request) async {
    final range = request.headers['range'];
    asked.add(range ?? 'all');
    final match = ranges && range != null ? RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range)! : null;
    final from = int.parse(match?[1] ?? '0');
    if (from >= file.length) return http.StreamedResponse(const Stream.empty(), 416);
    final last = math.min(int.tryParse(match?[2] ?? '') ?? file.length, file.length - 1);
    Stream<List<int>> body() async* {
      for (var at = from; at <= last;) {
        if (cut != null && at - from >= cut!) throw const SocketException('Disconnected');
        final end = [at + 10000, last + 1, if (cut != null) from + cut!].reduce(math.min);
        sent += end - at;
        yield Uint8List.sublistView(file, at, end);
        at = end;
      }
    }

    return http.StreamedResponse(
      body(),
      match == null ? 200 : 206,
      contentLength: last + 1 - from,
      headers: {if (match != null) 'content-range': 'bytes $from-$last/${file.length}'},
    );
  }
}

const _big = 100000;

void main() {
  late Directory folder;
  late File installed, saved;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('destinova-patch-test-');
    installed = File('${folder.path}/base.apk');
    saved = File('${folder.path}/updates/update.apk');
  });
  tearDown(() => folder.delete(recursive: true));

  Future<void> update(_Site site, {Uint8List? expected}) => http.runWithClient(
    () => downloadTo(
      saved,
      Uri.parse('https://example.com/app.apk'),
      sha256.convert(expected ?? site.file).toString(),
      (_) {},
      waits: const [Duration.zero, Duration.zero, Duration.zero],
      installed: installed,
    ),
    () => MockClient.streaming((request, _) => site.answer(request)),
  );

  /// The new file is right, and nothing else is left.
  Future<void> expectWhole(_Site site) async {
    expect(sha256.convert(await saved.readAsBytes()), sha256.convert(site.file));
    expect(await saved.parent.list().length, 1);
  }

  final library = _bytes(1, 5 * _big), font = _bytes(2, _big), sound = _bytes(3, _big);

  test('only what changed is fetched', () async {
    await installed.writeAsBytes(
      _apk([
        _file('classes.dex', _bytes(10, 3 * _big)),
        _file('lib/voice.so', library, padding: 7),
        _file('gone.bin', _bytes(11, _big)),
        _file('font.ttf', font),
        _file('sound.wav', sound),
        _file('sound2.wav', sound, streamed: true),
        for (var i = 0; i < 40; i++) _file('small$i.txt', _bytes(100 + i, 2000), padding: i % 4),
        _file('alone.txt', _bytes(12, 2000)),
        _file('resources.arsc', _bytes(4, 3 * _big)),
      ], signature: 4000),
    );
    final site = _Site(
      _apk([
        _file('new.bin', _bytes(20, _big)),
        _file('font.ttf', font, padding: 3), // moved, aligned another way
        _file('classes.dex', _bytes(21, 3 * _big)), // changed
        _file('lib/voice.so', library),
        _file('new2.bin', _bytes(22, 1000)),
        _file('alone.txt', _bytes(12, 2000)), // the same, but not worth asking for what's around it apart
        _file('new3.bin', _bytes(23, 1000)),
        for (var i = 0; i < 40; i++) _file('small$i.txt', _bytes(100 + i, 2000), padding: i % 4), // worth it together
        _file('sound.wav', sound), // was somewhere else, but still comes right after what's copied before it
        _file('sound2.wav', sound, streamed: true), // its sizes come after its data
        _file('resources.arsc', _bytes(4, 3 * _big)), // the same, but the signature comes after it
      ], signature: 6000),
    );
    await update(site);
    await expectWhole(site);
    // How big it is, its end, what's before the font, the library and the small files, and what's after those.
    expect(site.asked.length, 6);
    expect(site.asked, isNot(contains('all')));
    var headers = 30 + 'sound.wav'.length; // copied too, but for the first small file's
    for (var i = 1; i < 40; i++) {
      headers += 30 + 'small$i.txt'.length + i % 4;
    }
    final copied = font.length + library.length + 40 * 2000 + sound.length + headers;
    expect(site.sent, 1 + site.file.length - copied);
  });

  test('a file that changed completely, or a copy of another kind, comes in as before', () async {
    final site = _Site(_apk([_file('a', _bytes(30, _big)), _file('b', _bytes(31, _big)), _file('c', _bytes(32, _big))]));
    for (final other in [
      _apk([_file('a', _bytes(33, _big)), _file('b', _bytes(34, _big))]),
      _bytes(35, 1000),
      Uint8List(0),
      null,
    ]) {
      if (other == null) {
        await installed.delete();
      } else {
        await installed.writeAsBytes(other);
      }
      site
        ..asked.clear()
        ..sent = 0;
      await update(site);
      await expectWhole(site);
      expect(site.asked, contains('all'));
      expect(site.sent, lessThan(site.file.length + 260 * 1024), reason: 'no more than its end twice');
      await saved.delete();
    }
  });

  test('a server that only sends whole files, or not a ZIP file, is no trouble', () async {
    await installed.writeAsBytes(_apk([_file('font.ttf', font), _file('z', _bytes(40, 100))]));
    var site = _Site(_apk([_file('font.ttf', font), _file('z', _bytes(41, 100))]), ranges: false);
    await update(site);
    await expectWhole(site);
    expect(site.asked, ['bytes=0-0', 'all']);
    await saved.delete();
    site = _Site(_bytes(42, 3 * _big));
    await update(site);
    await expectWhole(site);
  });

  test('something behind an entry\'s data is noticed before more is fetched', () async {
    await installed.writeAsBytes(_apk([_file('lib', library), _file('font.ttf', font), _file('z', _bytes(50, 100))]));
    final site = _Site(
      _apk([_file('lib', library), _file('font.ttf', font, gap: 9), _file('new', _bytes(51, _big)), _file('z', font)]),
    );
    await update(site);
    await expectWhole(site);
    expect(site.sent, lessThan(site.file.length), reason: 'what was put together before it stays');
  });

  test('other bytes with the same checksum: all of it is fetched, and the next start knows', () async {
    // The installed app says it has the font, but has something else.
    await installed.writeAsBytes(
      _apk([_file('font.ttf', sound, crc: _crc(font)), _file('lib', library), _file('z', _bytes(60, 100))]),
    );
    final files = [_file('font.ttf', font), _file('lib', library), _file('z', _bytes(61, 100))];
    var site = _Site(_apk(files));
    await update(site);
    await expectWhole(site);
    expect(site.asked.last, 'all');

    // The connection goes for good after that was found out: the next start doesn't begin with the copy again.
    await saved.delete();
    site = _Site(_apk(files));
    var gone = false;
    await expectLater(
      http.runWithClient(
        () => downloadTo(
          saved,
          Uri.parse('https://example.com/app.apk'),
          sha256.convert(site.file).toString(),
          (_) {},
          waits: const [Duration.zero, Duration.zero, Duration.zero],
          installed: installed,
        ),
        () => MockClient.streaming((request, _) async {
          if (gone) throw const SocketException('Offline');
          if (!request.headers.containsKey('range')) {
            gone = true;
            site.cut = 250000;
          }
          return site.answer(request);
        }),
      ),
      throwsA(isA<SocketException>()),
    );
    expect(await saved.exists(), isFalse);
    site
      ..cut = null
      ..asked.clear();
    await update(site);
    await expectWhole(site);
    expect(site.asked, ['bytes=250000-']);
  });

  test('a broken connection goes on with only the changed parts', () async {
    await installed.writeAsBytes(
      _apk([_file('lib', library), _file('code', _bytes(70, 6 * _big)), _file('font.ttf', font), _file('z', sound)]),
    );
    final site = _Site(
      _apk([_file('lib', library), _file('code', _bytes(71, 6 * _big)), _file('font.ttf', font), _file('z', font)]),
      cut: 262144, // its end comes in whole
    );
    await update(site);
    await expectWhole(site);
    expect(site.asked, isNot(contains('all')));
    expect(site.asked.length, 5, reason: 'the 540,000 bytes that changed broke twice');
    expect(site.sent, lessThan(site.file.length - library.length + 10000));

    // The app was closed in the middle: the next start does the same from there.
    await saved.delete();
    final part = File('${saved.path}.${sha256.convert(site.file).toString().substring(0, 16)}.part');
    for (final have in [1, 450000, 600000, site.file.length]) {
      await part.writeAsBytes(Uint8List.sublistView(site.file, 0, have));
      site
        ..cut = null
        ..asked.clear()
        ..sent = 0;
      await update(site);
      await expectWhole(site);
      expect(site.asked, isNot(contains('all')));
      expect(site.sent, lessThan(site.file.length - library.length + 10000));
      if (have == site.file.length) expect(site.asked, isEmpty);
      await saved.delete();
    }
  });

  test('parts that never come don\'t keep the update from coming', () async {
    await installed.writeAsBytes(_apk([_file('lib', library), _file('font.ttf', font), _file('z', _bytes(80, 100))]));
    final site = _Site(
      _apk([_file('lib', library), _file('new', _bytes(81, _big)), _file('font.ttf', font), _file('z', sound)]),
    );
    var parts = 0;
    Future<void> updateBut(bool Function(String range) broken) => http.runWithClient(
      () => downloadTo(
        saved,
        Uri.parse('https://example.com/app.apk'),
        sha256.convert(site.file).toString(),
        (_) {},
        waits: const [Duration.zero, Duration.zero, Duration.zero],
        installed: installed,
      ),
      () => MockClient.streaming((request, _) async {
        final range = request.headers['range'] ?? 'all';
        if (broken(range)) {
          parts++;
          throw const SocketException('Disconnected');
        }
        return site.answer(request);
      }),
    );
    // Every request for a part from here to there.
    final part = RegExp(r'^bytes=\d+-\d+$');
    await updateBut(part.hasMatch);
    await expectWhole(site);
    expect(site.asked, ['all']);
    expect(parts, 1);
    // The first ones work: a few tries, then the rest as one.
    await saved.delete();
    site.asked.clear();
    parts = 0;
    await updateBut((range) => part.hasMatch(range) && site.asked.length >= 2);
    await expectWhole(site);
    expect(parts, 4);
    expect(site.asked.last, matches(r'^bytes=\d+-$'));
  });

  test('a wrong new file is never installed', () async {
    await installed.writeAsBytes(_apk([_file('lib', library), _file('z', _bytes(90, 100))]));
    final site = _Site(_apk([_file('lib', library), _file('z', _bytes(91, 100))]));
    await expectLater(update(site, expected: _bytes(92, 10)), throwsA(isA<FileSystemException>()));
    expect(await saved.exists(), isFalse);
    await clearFor(saved);
    expect(await saved.parent.list().isEmpty, isTrue);
  });
}
