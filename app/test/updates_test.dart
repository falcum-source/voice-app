import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:destinova/updater.dart';
import 'package:destinova/updater_install_io.dart' show downloadTo;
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

  test('a connection lost during a download leaves no partial installer behind', () async {
    final folder = await Directory.systemTemp.createTemp('destinova-update-test-');
    addTearDown(() => folder.delete(recursive: true));
    final saved = File('${folder.path}/installer');
    Stream<List<int>> interrupted() async* {
      yield [1, 2, 3];
      throw const SocketException('Disconnected');
    }

    await http.runWithClient(() async {
      await expectLater(
        downloadTo(saved, Uri.parse('https://example.com/setup'), _sha, (_) {}),
        throwsA(isA<SocketException>()),
      );
    }, () => MockClient.streaming((req, _) async => http.StreamedResponse(interrupted(), 200)));
    expect(await folder.list().isEmpty, isTrue);
  });

  test('what a closed app left of an earlier download goes with the next one', () async {
    final folder = await Directory.systemTemp.createTemp('destinova-update-test-');
    addTearDown(() => folder.delete(recursive: true));
    final left = File('${folder.path}/destinova-old/download');
    final running = File('${folder.path}/destinova-now/download');
    final other = File('${folder.path}/another/download');
    for (final file in [left, running, other]) {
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
    expect(await running.exists(), isTrue);
    expect(await other.exists(), isTrue);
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
