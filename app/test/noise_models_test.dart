import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:destinova/noise_models_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const data = [1, 2, 3, 4, 5];
  final checksum = sha256.convert(data).toString();
  late Directory temp;
  late File file;
  late File part;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('noise-model-');
    file = File('${temp.path}/dfn/model');
    part = File('${file.path}.part');
  });
  tearDown(() => temp.delete(recursive: true));

  test('the first call and any other waiters get the model as soon as the download finishes', () async {
    final ready = Completer<bool>();
    var started = 0;
    Future<bool> download() {
      started++;
      return ready.future;
    }

    final first = fetchModelOnce(2, download);
    final second = fetchModelOnce(2, download);
    expect(started, 1);
    expect(await fetchModelOnce(0, () async => false), isFalse);
    ready.complete(true);
    expect(await Future.wait([first, second]).timeout(const Duration(seconds: 1)), [true, true]);
    expect(await fetchModelOnce(2, () async => false), isFalse);
  });

  test('a failed model request reaches every waiter and a later request can retry', () async {
    Future<bool> download() async => throw const SocketException('Disconnected');
    final first = fetchModelOnce(2, download);
    final second = fetchModelOnce(2, download);
    await expectLater(
      Future.wait([first, second]).timeout(const Duration(seconds: 1)),
      throwsA(isA<SocketException>()),
    );
    expect(await fetchModelOnce(2, () async => true), isTrue);
  });

  test('a model becomes available only after its last chunk is verified', () async {
    Stream<List<int>> chunks() async* {
      yield data.sublist(0, 3);
      expect(await file.exists(), isFalse);
      yield data.sublist(3);
    }

    expect(await saveNoiseModel(file, chunks(), checksum, data.length), isTrue);
    expect(await file.readAsBytes(), data);
    expect(await part.exists(), isFalse);
  });

  test('a failed download leaves a cached model intact and permits a retry', () async {
    await file.create(recursive: true);
    await file.writeAsBytes([0]);
    Future<bool> save(Stream<List<int>> stream) => saveNoiseModel(file, stream, checksum, data.length);

    expect(await save(Stream.value(data.take(3).toList())), isFalse);
    expect(await save(Stream.value([1, 2, 3, 4, 0])), isFalse);
    await expectLater(save(Stream.value([...data, 6])), throwsFormatException);
    await expectLater(save(Stream.error(const SocketException('Disconnected'))), throwsA(isA<SocketException>()));
    expect(await file.readAsBytes(), [0]);
    expect(await part.exists(), isFalse);
    expect(await save(Stream.value(data)), isTrue);
    expect(await file.readAsBytes(), data);
  });
}
