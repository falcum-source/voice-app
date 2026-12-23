import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:destinova/android_update.dart' show firstLoad;
import 'package:destinova/updater.dart';
import 'package:destinova/updater_install_io.dart' show clearFor, downloadApart, downloadTo, shareDownload, spaced;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _server = 'https://example.com/voice';
final _sha = 'ab' * 32;

Map<String, dynamic> _manifest() => {
  'version': '0.1.25',
  'name': '0.1.2-test.25',
  'build': 25,
  'windows': {'url': 'downloads/setup.exe', 'sha256': _sha.toUpperCase()},
  'android': {
    'version': '0.1.19',
    'name': '0.1.1',
    'build': 19,
    'url': 'https://cdn.example.com/app.apk',
    'sha256': _sha,
  },
};

Future<AvailableUpdate?> _check(Object data, {int status = 200, String? token}) => http.runWithClient(
  () => fetchUpdate(
    _server,
    android: defaultTargetPlatform == TargetPlatform.android,
    currentVersion: '0.1.1',
    currentBuild: 20,
    token: token,
  ),
  () => MockClient((req) async {
    expect(req.url.toString(), '$_server/downloads/latest.json');
    // The sign-in goes along only when there is one (the server then answers with the build that person may have).
    expect(req.headers['authorization'], token == null ? isNull : 'Bearer $token');
    return http.Response(jsonEncode(data), status);
  }),
);

const _noWaits = [Duration.zero, Duration.zero, Duration.zero];
final _setup = Uri.parse('https://example.com/setup');

/// A folder of its own for the installer, gone after the test.
Future<Directory> _folder() async {
  final folder = await Directory.systemTemp.createTemp('destinova-update-test-');
  addTearDown(() => folder.delete(recursive: true));
  return folder;
}

/// A server with [file] that closes the connection after [cut] bytes of an answer, and continues with Range like the
/// site and GitHub do unless [ranges] is off. The Range headers asked for go in [asked].
class _Site {
  _Site(this.file, {this.cut, this.ranges = true});
  List<int> file;
  int? cut;
  bool ranges;
  final asked = <String?>[];

  Future<http.StreamedResponse> _answer(http.BaseRequest request) async {
    final range = request.headers['range'];
    asked.add(range);
    final from = ranges && range != null ? int.parse(RegExp(r'^bytes=(\d+)-$').firstMatch(range)![1]!) : 0;
    if (from > 0 && from >= file.length) return http.StreamedResponse(const Stream.empty(), 416);
    Stream<List<int>> body() async* {
      final end = cut == null || from + cut! >= file.length ? file.length : from + cut!;
      yield file.sublist(from, end);
      if (end < file.length) throw const SocketException('Disconnected');
    }

    return http.StreamedResponse(
      body(),
      from > 0 ? 206 : 200,
      contentLength: file.length - from,
      headers: {if (from > 0) 'content-range': 'bytes $from-${file.length - 1}/${file.length}'},
    );
  }

  Future<String> download(File to, String hash, {void Function(double)? onProgress}) => http.runWithClient(
    () => downloadTo(to, _setup, hash, onProgress ?? (_) {}, waits: _noWaits),
    () => MockClient.streaming((request, _) => _answer(request)),
  );
}

class _Loads extends ChangeNotifier {
  bool starting = true;
  bool get watched => hasListeners;
  void changed() => notifyListeners();
}

/// Counts the files opened to read all of them, and names every file used.
base class _Reads extends IOOverrides {
  final files = <String>[];
  int count = 0;

  @override
  File createFile(String path) {
    files.add(path);
    return _ReadFile(super.createFile(path), () => count++);
  }
}

class _ReadFile implements File {
  _ReadFile(this._file, this._read);
  final File _file;
  final void Function() _read;

  @override
  Stream<List<int>> openRead([int? start, int? end]) {
    _read();
    return _file.openRead(start, end);
  }

  @override
  String get path => _file.path;
  @override
  Directory get parent => _file.parent;
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<int> length() => _file.length();
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) => _file.open(mode: mode);
  @override
  Future<File> rename(String newPath) => _file.rename(newPath);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _file.delete(recursive: recursive);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError('${invocation.memberName}');
}

void main() {
  testWidgets('a failed or incomplete check is distinct from being up to date', (tester) async {
    await expectLater(_check({}, status: 503), throwsA(isA<Exception>()));
    await expectLater(_check({}), throwsA(isA<Exception>()));
    final broken = _manifest();
    broken['windows']['sha256'] = 'truncated';
    await expectLater(_check(broken), throwsA(isA<Exception>()));
    for (final url in ['file:///tmp/bad', 'http://example.com/download.exe', 'https://user@site.test/setup.exe', '']) {
      final unsafe = _manifest();
      unsafe['windows']['url'] = url;
      await expectLater(_check(unsafe), throwsA(isA<Exception>()));
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows follows the build number, site base path, display name and checksum', (tester) async {
    final update = await _check(_manifest());
    expect(update?.version, '0.1.2-test.25');
    expect(update?.url.toString(), '$_server/downloads/setup.exe');
    expect(update?.sha256, _sha);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a signed-in check sends the sign-in', (tester) async {
    expect((await _check(_manifest(), token: 'abc'))?.version, '0.1.2-test.25');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a Windows-only release leaves Android up to date', (tester) async {
    expect(await _check(_manifest()), isNull);
    final manifest = _manifest();
    manifest['android']['build'] = 21;
    final update = await _check(manifest);
    expect(update?.version, '0.1.1');
    expect(update?.url.toString(), 'https://cdn.example.com/app.apk');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('a valid installer is reused and failed replacements leave the old copy intact', () async {
    final folder = await Directory.systemTemp.createTemp('destinova-update-test-');
    addTearDown(() => folder.delete(recursive: true));
    final saved = File('${folder.path}/installer');
    final url = Uri.parse('https://example.com/setup');
    final bytes = utf8.encode('verified replacement');
    final hash = sha256.convert(bytes).toString();
    var count = 0;
    var status = 200;
    var body = utf8.encode('broken');
    final progress = <double>[];
    Future<String> fetch() => http.runWithClient(
      () => downloadTo(saved, url, hash, progress.add),
      () => MockClient((req) async {
        count++;
        return http.Response.bytes(body, status);
      }),
    );
    await saved.writeAsString('previous copy');
    await expectLater(fetch(), throwsA(isA<FileSystemException>()));
    expect(await saved.readAsString(), 'previous copy');
    status = 502;
    await expectLater(fetch(), throwsA(isA<HttpException>()));
    expect(await saved.readAsString(), 'previous copy');
    body = bytes;
    status = 200;
    expect(await fetch(), saved.path);
    expect(await saved.readAsBytes(), bytes);
    expect(progress.last, 1);
    expect(await fetch(), saved.path);
    expect(count, 3);
    expect(await folder.list().length, 1);
  });

  test('a connection lost during a download never gives a partial installer', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    Stream<List<int>> interrupted() async* {
      yield [1, 2, 3];
      throw const SocketException('Disconnected');
    }

    var count = 0;
    await http.runWithClient(() async {
      await expectLater(
        downloadTo(saved, _setup, _sha, (_) {}, waits: _noWaits),
        throwsA(isA<SocketException>()),
      );
    }, () => MockClient.streaming((req, _) async {
      count++;
      return http.StreamedResponse(interrupted(), 200);
    }));
    expect(await saved.exists(), isFalse);
    expect(count, 4, reason: 'three more tries that bring nothing new');
    // What did come in waits under another name for the next try.
    expect((await folder.list().toList()).single.path, endsWith('.part'));
  });

  test('a broken download goes on where it was', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final bytes = List.generate(1000, (i) => i * 7 % 256);
    final site = _Site(bytes, cut: 400);
    final progress = <double>[];
    expect(await site.download(saved, sha256.convert(bytes).toString(), onProgress: progress.add), saved.path);
    expect(site.asked, [null, 'bytes=400-', 'bytes=800-']);
    expect(progress, [.4, .8, 1]);
    expect(await saved.readAsBytes(), bytes);
    expect(await folder.list().length, 1);
  });

  test('the next start goes on with what an earlier one got', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final bytes = List.generate(1000, (i) => i * 7 % 256);
    final hash = sha256.convert(bytes).toString();
    final site = _Site(bytes, cut: 300);
    // The connection breaks and then there's none.
    var count = 0;
    await http.runWithClient(
      () => expectLater(
        downloadTo(saved, _setup, hash, (_) {}, waits: _noWaits),
        throwsA(isA<SocketException>()),
      ),
      () => MockClient.streaming((request, _) async =>
          count++ == 0 ? site._answer(request) : throw const SocketException('Offline')),
    );
    expect(count, 4);
    expect(await saved.exists(), isFalse);
    site
      ..asked.clear()
      ..cut = null;
    expect(await site.download(saved, hash), saved.path);
    expect(site.asked, ['bytes=300-']);
    expect(await saved.readAsBytes(), bytes);
    // All of it was in, but the app closed before the file got its name.
    await saved.rename('${saved.path}.${hash.substring(0, 16)}.part');
    site.asked.clear();
    expect(await site.download(saved, hash), saved.path);
    expect(site.asked, isEmpty);
    expect(await folder.list().length, 1);
  });

  test('a server that only sends whole files, or another file, starts the download again', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final bytes = List.generate(1000, (i) => i * 7 % 256);
    final hash = sha256.convert(bytes).toString();
    final part = File('${saved.path}.${hash.substring(0, 16)}.part');
    // No Range: the whole file comes again.
    await part.writeAsBytes(bytes.sublist(0, 300));
    var site = _Site(bytes, ranges: false);
    expect(await site.download(saved, hash), saved.path);
    expect(site.asked, ['bytes=300-']);
    expect(await saved.readAsBytes(), bytes);
    // What was here isn't the start of this file: found out from the fingerprint, then once from the start.
    await saved.delete();
    await part.writeAsBytes(List.filled(300, 9));
    site = _Site(bytes);
    expect(await site.download(saved, hash), saved.path);
    expect(site.asked, ['bytes=300-', null]);
    expect(await saved.readAsBytes(), bytes);
    // More of it than there is on the server.
    await saved.delete();
    await part.writeAsBytes(List.filled(2000, 9));
    site = _Site(bytes);
    expect(await site.download(saved, hash), saved.path);
    expect(site.asked, ['bytes=2000-', null]);
    // The rest of something else: an answer from another place than asked for isn't put behind it.
    await saved.delete();
    await part.writeAsBytes(bytes.sublist(0, 300));
    final asked = <String?>[];
    await http.runWithClient(
      () => downloadTo(saved, _setup, hash, (_) {}, waits: _noWaits),
      () => MockClient((request) async {
        asked.add(request.headers['range']);
        return request.headers['range'] == null
            ? http.Response.bytes(bytes, 200)
            : http.Response.bytes(bytes.sublist(200), 206, headers: {'content-range': 'bytes 200-999/1000'});
      }),
    );
    expect(asked, ['bytes=300-', null]);
    expect(await saved.readAsBytes(), bytes);
    // Wrong from the start as well: said after that one more time, with nothing left behind.
    await saved.delete();
    await part.writeAsBytes(List.filled(300, 9));
    site = _Site(List.filled(1000, 8));
    await expectLater(site.download(saved, hash), throwsA(isA<FileSystemException>()));
    expect(site.asked, ['bytes=300-', null]);
    expect(await folder.list().isEmpty, isTrue);
  });

  test('an answer of no use that breaks off as well doesn\'t end the download', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final bytes = List.generate(1000, (i) => i * 7 % 256);
    final hash = sha256.convert(bytes).toString();
    await File('${saved.path}.${hash.substring(0, 16)}.part').writeAsBytes(bytes.sublist(0, 300));
    final broken = StreamController<List<int>>(onCancel: () async => throw const SocketException('Disconnected'));
    var count = 0;
    await http.runWithClient(
      () => downloadTo(saved, _setup, hash, (_) {}, waits: _noWaits),
      () => MockClient.streaming((request, _) async => count++ == 0
          ? http.StreamedResponse(broken.stream, 416)
          : http.StreamedResponse(Stream.value(bytes), 200, contentLength: bytes.length)),
    );
    expect(count, 2);
    expect(await saved.readAsBytes(), bytes);
  });

  test('a download that came in whole is not read again, and a wrong one is still found out', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final bytes = List.generate(1000, (i) => i * 7 % 256);
    final hash = sha256.convert(bytes).toString();
    final reads = _Reads();
    Future<String> download({bool readBack = false}) => IOOverrides.runWithIOOverrides(
      () => http.runWithClient(
        () => downloadTo(File(saved.path), _setup, hash, (_) {}, waits: _noWaits, readBack: readBack),
        // Broken once on the way: both pieces count.
        () => MockClient.streaming((request, _) => _Site(bytes, cut: 600)._answer(request)),
      ),
      reads,
    );
    expect(await download(), saved.path);
    expect(await saved.readAsBytes(), bytes);
    expect(reads.count, 0);
    // The one saved already is always checked from the disk.
    expect(await download(), saved.path);
    expect(reads.count, 1);
    // Windows: as it is on the disk, before it's run.
    await saved.delete();
    reads.count = 0;
    expect(await download(readBack: true), saved.path);
    expect(reads.count, 1);

    await saved.delete();
    reads.count = 0;
    final other = _Site(List.filled(1000, 8));
    await IOOverrides.runWithIOOverrides(
      () => expectLater(other.download(File(saved.path), hash), throwsA(isA<FileSystemException>())),
      reads,
    );
    expect(other.asked, [null]);
    expect(reads.count, 0);
    expect(await folder.list().isEmpty, isTrue);
  });

  test('the download runs on a thread of its own', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final bytes = List.generate(300000, (i) => i * 7 % 256);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      if (request.uri.path != '/setup') {
        request.response.statusCode = 404;
      } else {
        request.response
          ..contentLength = bytes.length
          ..add(bytes);
      }
      unawaited(request.response.close());
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/setup');
    final progress = <double>[];
    final reads = _Reads();
    final path = await IOOverrides.runWithIOOverrides(
      () => downloadApart(saved, url, sha256.convert(bytes).toString(), progress.add),
      reads,
    );
    expect(path, saved.path);
    expect(await saved.readAsBytes(), bytes);
    expect(reads.files, isEmpty, reason: 'nothing of it is done here');
    expect(progress.last, 1);
    expect(progress.length, lessThanOrEqualTo(101));
    // What went wrong is told as before.
    await expectLater(downloadApart(saved, url, _sha, (_) {}), throwsA(isA<FileSystemException>()));
    await expectLater(downloadApart(saved, url.resolve('/gone'), _sha, (_) {}), throwsA(isA<HttpException>()));
    expect(await saved.readAsBytes(), bytes);
  });

  test('progress comes by the percent, and on a slow line at least every second', () async {
    final told = <double>[];
    final report = spaced(told.add);
    for (final progress in [.101, .102, .109, .11, .1101]) {
      report(progress);
    }
    expect(told, [.101, .11]);
    // The start's window says a download is stuck when the number is the same for 15 seconds.
    await Future<void>.delayed(const Duration(milliseconds: 1050));
    report(.1102);
    report(.1103);
    expect(told, [.101, .11, .1102]);
  });

  test('a refused download is not asked for again and keeps what there is', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final part = File('${saved.path}.${_sha.substring(0, 16)}.part');
    await part.writeAsBytes([1, 2, 3]);
    var count = 0;
    await http.runWithClient(
      () => expectLater(downloadTo(saved, _setup, _sha, (_) {}), throwsA(isA<HttpException>())),
      () => MockClient((request) async {
        count++;
        return http.Response('', 503);
      }),
    );
    await http.runWithClient(
      () => expectLater(downloadTo(saved, _setup, _sha, (_) {}), throwsA(isA<SocketException>())),
      () => MockClient((request) async {
        count++;
        throw const SocketException('Offline');
      }),
    );
    expect(count, 2);
    expect(await part.readAsBytes(), [1, 2, 3]);
  });

  test('everyone who wants the same update waits for one download', () async {
    final result = Completer<String>();
    late void Function(double) report;
    var starts = 0;
    Future<String> start(void Function(double) onProgress, Future<void> _) {
      starts++;
      report = onProgress;
      return result.future;
    }

    final launcher = <double>[], dialog = <double>[];
    final first = shareDownload(_sha, launcher.add, start);
    report(.25);
    final second = shareDownload(_sha, dialog.add, start);
    report(.5);
    result.complete('/installer');
    expect(await first, '/installer');
    expect(await second, '/installer');
    expect(launcher, [.25, .5]);
    expect(dialog, [.25, .5], reason: 'the one who joins sees how far it is at once');
    expect(starts, 1);
    // Once it's over (well or not), the next one starts anew.
    await expectLater(shareDownload(_sha, (_) {}, (_, _) async => throw Exception('Offline')), throwsException);
    expect(await shareDownload(_sha, (_) {}, (_, _) async => '/again'), '/again');
  });

  test('a quiet download is stopped, unless someone waits for it by then', () async {
    var starts = 0;
    late Completer<String> result;
    Future<String> start(void Function(double) _, Future<void> stop) {
      starts++;
      final running = result = Completer<String>();
      stop.then((_) => Future<void>.delayed(const Duration(milliseconds: 20)))
          .then((_) => running.completeError(const HttpException('Stopped')));
      return running.future;
    }

    // Nobody else: it ends.
    var stop = Completer<void>();
    var quiet = shareDownload(_sha, (_) {}, start, stop: stop.future);
    var ended = expectLater(quiet, throwsA(isA<HttpException>()));
    stop.complete();
    await ended;
    expect(starts, 1);

    // "Check for updates" joined it: stopping it does nothing.
    stop = Completer();
    quiet = shareDownload(_sha, (_) {}, start, stop: stop.future);
    var wanted = shareDownload(_sha, (_) {}, start);
    stop.complete();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(starts, 2);
    result.complete('/installer');
    expect(await wanted, '/installer');
    expect(await quiet, '/installer');

    // Asked for while it's being stopped: it goes on right after.
    stop = Completer();
    quiet = shareDownload(_sha, (_) {}, start, stop: stop.future);
    ended = expectLater(quiet, throwsA(isA<HttpException>()));
    stop.complete();
    await Future<void>.delayed(Duration.zero);
    wanted = shareDownload(_sha, (_) {}, start);
    expect(starts, 3);
    await ended;
    await Future<void>.delayed(Duration.zero);
    expect(starts, 4);
    result.complete('/installer');
    expect(await wanted, '/installer');
  });

  test('a stopped download ends at once and keeps what there is for the next one', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final bytes = List.generate(300000, (i) => i * 7 % 256);
    final hash = sha256.convert(bytes).toString();
    final asked = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final range = request.headers.value('range');
      asked.add(range);
      final from = range == null ? 0 : int.parse(RegExp(r'^bytes=(\d+)-$').firstMatch(range)![1]!);
      final response = request.response..contentLength = bytes.length - from;
      if (from > 0) {
        response
          ..statusCode = 206
          ..headers.set('content-range', 'bytes $from-${bytes.length - 1}/${bytes.length}');
      }
      if (range == null) {
        // The rest never comes.
        response
          ..add(bytes.sublist(0, 100000))
          ..flush();
        return;
      }
      response.add(bytes.sublist(from));
      await response.close();
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/setup');
    final stop = Completer<void>();
    final since = Stopwatch()..start();
    await expectLater(
      downloadApart(saved, url, hash, (progress) {
        if (progress > .3 && !stop.isCompleted) stop.complete();
      }, stop: stop.future),
      throwsA(isA<Exception>()),
    );
    expect(since.elapsed, lessThan(const Duration(seconds: 10)), reason: 'not after the 30 seconds of a stall');
    expect(await saved.exists(), isFalse);
    final part = (await folder.list().toList()).single as File;
    expect(await part.length(), 100000);
    // Someone wants it now.
    expect(await downloadApart(saved, url, hash, (_) {}), saved.path);
    expect(asked, [null, 'bytes=100000-']);
    expect(await saved.readAsBytes(), bytes);
  });

  test('a saved build that is no longer offered is never the one installed', () async {
    final folder = await _folder();
    final saved = File('${folder.path}/installer');
    final held = [1, 2, 3], released = [4, 5, 6];
    await _Site(held).download(saved, sha256.convert(held).toString());
    // The server now names another build for this person.
    final path = await _Site(released).download(saved, sha256.convert(released).toString());
    expect(await File(path).readAsBytes(), released);
    // Or none at all: nothing is installed, and the saved one goes.
    await clearFor(saved);
    expect(await folder.list().isEmpty, isTrue);
  });

  test('an installed update takes its installer and unfinished downloads along', () async {
    final folder = await _folder();
    final update = File('${folder.path}/DestinovaSetup-update.exe');
    final gone = [
      update,
      File('${update.path}.attempt'),
      File('${update.path}.${'ab' * 8}.part'),
      File('${update.path}.${'cd' * 8}.1766450000000000.part'),
    ];
    final kept = [
      File('${folder.path}/DestinovaSetup-update.log'),
      File('${folder.path}/DestinovaTestSetup-update.exe'),
      File('${folder.path}/DestinovaTestSetup-update.exe.${'ab' * 8}.part'),
    ];
    for (final file in [...gone, ...kept]) {
      await file.writeAsString('x');
    }
    await clearFor(update);
    for (final file in gone) {
      expect(await file.exists(), isFalse, reason: file.path);
    }
    for (final file in kept) {
      expect(await file.exists(), isTrue, reason: file.path);
    }
    await clearFor(update); // nothing there is fine too
  });

  test('what a closed app left of an earlier download goes with the next one', () async {
    final folder = await Directory.systemTemp.createTemp('destinova-update-test-');
    addTearDown(() => folder.delete(recursive: true));
    final left = File('${folder.path}/destinova-old/download');
    final running = File('${folder.path}/destinova-now/download');
    final other = File('${folder.path}/another/download');
    final olderPart = File('${folder.path}/installer.${'cd' * 8}.part');
    for (final file in [left, running, other, olderPart]) {
      await file.create(recursive: true);
    }
    for (final file in [left, other]) {
      await file.setLastModified(DateTime.now().subtract(const Duration(days: 1)));
    }
    final bytes = utf8.encode('installer');
    await http.runWithClient(
      () => downloadTo(File('${folder.path}/installer'), Uri.parse('https://example.com/setup'),
          sha256.convert(bytes).toString(), (_) {}),
      () => MockClient((req) async => http.Response.bytes(bytes, 200)),
    );
    expect(await left.parent.exists(), isFalse);
    expect(await olderPart.exists(), isFalse, reason: 'part of an update nobody gets any more');
    expect(await running.exists(), isTrue);
    expect(await other.exists(), isTrue);
  });

  testWidgets('the check at the start is asked early, and still fails to whoever waits for it later', (tester) async {
    // Failed before the app got to waiting for it: no error of its own, and the start hears of it.
    final offline = StartCheck(() async => throw Exception('Offline'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    await expectLater(offline.answer, throwsException);

    // The app was ready before the answer came.
    var result = Completer<AvailableUpdate?>();
    var check = StartCheck(() => result.future)..opensAfter(Future.value());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    result.complete(null);
    expect(await check.answer, isNull);
    expect(check.waited, greaterThan(const Duration(milliseconds: 40)));
    expect(check.took, greaterThanOrEqualTo(check.waited));

    // The answer was there first.
    final ready = Completer<void>();
    result = Completer()..complete(AvailableUpdate('0.2.0', _setup, _sha));
    check = StartCheck(() => result.future)..opensAfter(ready.future);
    expect((await check.answer)?.version, '0.2.0');
    final took = check.took;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    ready.complete();
    await tester.pump();
    expect(check.took, took);
    expect(check.waited, Duration.zero);
  });

  testWidgets('the Android update waits for the first chats, not for ever', (tester) async {
    final state = _Loads();
    var done = false;
    unawaited(firstLoad(state, () => state.starting).then((_) => done = true));
    await tester.pump(const Duration(seconds: 5));
    state.changed();
    await tester.pump();
    expect(done, isFalse);
    state
      ..starting = false
      ..changed();
    await tester.pump();
    expect(done, isTrue);
    expect(state.watched, isFalse);
    // Nothing to load, or already in.
    done = false;
    unawaited(firstLoad(state, () => state.starting).then((_) => done = true));
    await tester.pump();
    expect(done, isTrue);
    // A connection that doesn't get there.
    state.starting = true;
    done = false;
    unawaited(firstLoad(state, () => state.starting).then((_) => done = true));
    await tester.pump(const Duration(seconds: 14));
    expect(done, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(done, isTrue);
    expect(state.watched, isFalse);
  });

  test('Windows checks once per sign-in, allowing for small differences in the boot time', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(firstStartThisSession(prefs, ['--session=abc:500']), isTrue);
    expect(firstStartThisSession(prefs, ['--session=abc:511']), isTrue, reason: 'failed checks can retry');
    await recordUpdateCheck(prefs, ['--session=abc:500']);
    expect(firstStartThisSession(prefs, ['--session=abc:511']), isFalse);
    expect(firstStartThisSession(prefs, ['--session=abc:4000']), isTrue);
    expect(firstStartThisSession(prefs, ['--session=def:4000']), isTrue);
    expect(firstStartThisSession(prefs, []), isTrue);
  });
}
