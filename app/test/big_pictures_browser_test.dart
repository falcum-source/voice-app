// The website's side of big_pictures_test.dart: what's chosen, pasted or dropped there.
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:destinova/api.dart' show ApiException;
import 'package:destinova/browser_pictures.dart';
import 'package:destinova/picked_files.dart' show startOf;
import 'package:destinova/pictures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:web/web.dart' as web;

void main() {
  // A GIF of 40 x 30, as far as its first bytes say.
  final start = Uint8List.fromList([...'GIF89a'.codeUnits, 40, 0, 30, 0, 0, 0, 0]);

  web.File file(String name, String type, int length) => web.File(
    [start.toJS, Uint8List(length - start.length).toJS].toJS,
    name,
    web.FilePropertyBag(type: type),
  );

  test('a chosen GIF too big to send isn’t read, one that can be is', () async {
    for (final (length, read) in [(maxPictureBytes + 1, false), (maxPictureBytes, true)]) {
      final picked = file('a.gif', 'image/gif', length);
      final url = web.URL.createObjectURL(picked);
      addTearDown(() => web.URL.revokeObjectURL(url));
      final chosen = XFile(url, name: 'a.gif', length: length);
      final first = await startOf(chosen);
      expect(first.length, inInclusiveRange(start.length, length - 1)); // a piece of it
      expect(startsAsGif(first), isTrue);
      expect((await readPicture(chosen))?.length, read ? length : null);
    }
    // One that can't be looked at is for the reading to say no to.
    expect(await startOf(XFile('blob:http://localhost/gone')), isEmpty);
  });

  test('a dropped GIF too big for a picture is refused, but still goes as a file when it was dropped as one', () async {
    final pictures = <Future<Uint8List> Function()>[];
    final others = <({String name, int size, Future<Uint8List> Function() read})>[];
    final stop = listenForBrowserPictures(
      wanted: () => true,
      onPictures: (dropped, _) => pictures.addAll(dropped),
      onDrop: () {},
      onFiles: others.addAll,
    );
    addTearDown(stop);
    const over = maxPictureBytes + 1;
    final data = web.DataTransfer();
    data.items.add(file('big.gif', 'image/gif', over));
    data.items.add(file('small.gif', 'image/gif', 100));
    data.items.add(file('big.backup', '', over));
    web.window.dispatchEvent(web.DragEvent('drop', web.DragEventInit(dataTransfer: data)));
    expect((pictures.length, others.length), (2, 1));
    await expectLater(
      pictures.first(),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', 'That picture is too big (20 MB at most).')),
    );
    expect((await pictures.last()).length, 100);
    expect((others.single.name, others.single.size), ('big.backup', over));
    expect((await others.single.read()).length, over);
  });
}
