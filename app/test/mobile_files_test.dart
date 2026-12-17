import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:destinova/file_saver_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('simultaneous downloads preserve existing and new contents', () async {
    final dir = await Directory.systemTemp.createTemp('destinova-files-');
    addTearDown(() => dir.delete(recursive: true));
    final original = await saveUniqueFile(dir, 'report.pdf', Uint8List.fromList([0]));
    final files = await Future.wait([
      for (final n in [1, 2]) saveUniqueFile(dir, 'report.pdf', Uint8List.fromList([n])),
    ]);
    expect(await original.readAsBytes(), [0]);
    expect(files.map((f) => f.uri.pathSegments.last), unorderedEquals(['report (2).pdf', 'report (3).pdf']));
    for (var i = 0; i < files.length; i++) {
      expect(await files[i].readAsBytes(), [i + 1]);
    }
    final long = await saveUniqueFile(dir, '${'文' * 110}.pdf', Uint8List(0));
    expect(utf8.encode(long.uri.pathSegments.last).length, lessThanOrEqualTo(255));
    expect(long.path, endsWith('.pdf'));
  });
}
