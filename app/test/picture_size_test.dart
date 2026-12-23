// pictureSizeOf: a picture's width and height read from its header, so a link card's picture takes its place
// before it's decoded (it was 0 high for a frame or more, and the chat jumped when it scrolled into view).
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart' show squarePicture, emojiPicture;
import 'package:destinova/banners.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/ticket_pictures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

// Tiny 37 x 21 pictures, made for this test.
const _pictures = {
  'png': 'iVBORw0KGgoAAAANSUhEUgAAACUAAAAVCAIAAABOhrD5AAAAJklEQVR4nGM8ISfHQEfARE/LRu0btW/UvlH7Ru0btW/UvlH7qAAAHhgBLsVnFNAAAAAASUVORK5CYII=',
  'gif':
      'R0lGODdhJQAVAIEAAMgeHgAAAAAAAAAAACwAAAAAJQAVAEAILwABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqRJkgEBADs=',
  'jpeg': '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P/2wBDARESEhgVGC8aGi9jQjhCY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2P/wAARCAAVACUDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDHooorhPqAooooAKKKKACiiigAooooAKKKKAP/2Q==',
  'jpegTurned': '/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P/2wBDARESEhgVGC8aGi9jQjhCY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2P/wAARCAAVACUDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDHooorhPqAooooAKKKKACiiigAooooAKKKKAP/2Q==',
  'webpLossy':
      'UklGRkgAAABXRUJQVlA4IDwAAAAwAwCdASolABUAPtFmrFCoJaQipWgBABoJZwDOsA8KmggAAP7qZf9VU9frW//jeP8l39u+yk8rGE8AAAA=',
  'webpLossless': 'UklGRh4AAABXRUJQVlA4TBEAAAAvJAAFAAdQjyLXo/+BiOh/AAA=',
  'webpAlpha': 'UklGRmwAAABXRUJQVlA4WAoAAAAQAAAAJAAAFAAAQUxQSAoAAAABB1DAiAhERP8DVlA4IDwAAAAwAwCdASolABUAPtFmrFCoJaQipWgBABoJZwDOsA8KmggAAP7qZf9VU9frW//jeP8l39u+yk8rGE8AAAA=',
};

class _Uploads extends Api {
  _Uploads() : super('http://test');
  final go = Completer<void>();
  final sent = <int>[];

  @override
  Future<ChatPicture> uploadPicture(String channelId, OutgoingPicture picture) async {
    sent.add(picture.bytes.single);
    await go.future;
    return ChatPicture('picture ${picture.bytes.single}', 1, 1);
  }
}

/// A made-up photo: red top left, green top right, blue bottom left and grey bottom right, with [noise] over it.
img.Image _photo(int width, int height, {int noise = 24}) {
  final random = Random(7);
  final photo = img.Image(width: width, height: height);
  for (final p in photo) {
    final n = random.nextInt(noise + 1), left = p.x < width ~/ 2, top = p.y < height ~/ 2;
    p.setRgb(
      top == left ? (top ? 220 : 128) - n : 20 + n,
      left ? 20 + n : (top ? 200 : 128) - n,
      top ? 20 + n : (left ? 220 : 128) - n,
    );
  }
  return photo;
}

/// The colours in the middle of a picture's quarters: r, g, b or -, by which is clearly the strongest.
String _quarters(Uint8List bytes) {
  final image = img.decodeImage(bytes)!;
  return [
    for (final (x, y) in [(1, 1), (3, 1), (1, 3), (3, 3)])
      switch (image.getPixel(image.width * x ~/ 4, image.height * y ~/ 4)) {
        final p when p.r > p.g + 80 && p.r > p.b + 80 => 'r',
        final p when p.g > p.r + 80 && p.g > p.b + 80 => 'g',
        final p when p.b > p.r + 80 && p.b > p.g + 80 => 'b',
        _ => '-',
      },
  ].join();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a big photo goes as a JPEG of at most 2048 pixels, the right way up', () async {
    final photo = _photo(2700, 1800);
    final sent = await preparePicture(img.encodeJpg(photo));
    expect((sent.type, pictureType(sent.bytes)), ('image/jpeg', 'image/jpeg'));
    expect((sent.width, sent.height), (2048, 1365));
    expect(pictureSizeOf(sent.bytes), (2048, 1365));
    expect(_quarters(sent.bytes), 'rgb-');
    final png = img.encodePng(img.copyResize(photo, width: 1600, interpolation: img.Interpolation.average));
    expect(sent.bytes.length, lessThan(png.length ~/ 2));

    // As a phone held upright saves it: lying down, with a note to turn it a quarter clockwise.
    photo.exif.imageIfd.orientation = 6;
    final turned = await preparePicture(img.encodeJpg(photo));
    expect((turned.type, turned.width, turned.height), ('image/jpeg', 1365, 2048));
    expect(pictureSizeOf(turned.bytes), (1365, 2048));
    expect(_quarters(turned.bytes), 'br-g');
  });

  test('what a JPEG would only make worse still goes as a PNG', () async {
    // Over 2 MB, but no bigger than the PNG would be.
    final heavy = img.encodeJpg(_photo(1600, 1200, noise: 90), quality: 100);
    expect(heavy.length, greaterThan(2 << 20));
    final small = await preparePicture(heavy);
    expect((small.type, small.width, small.height), ('image/png', 1600, 1200));

    final seeThrough = img.Image(width: 2700, height: 900, numChannels: 4)..clear(img.ColorRgba8(200, 0, 0, 0));
    img.fillRect(seeThrough, x1: 0, y1: 0, x2: 1349, y2: 899, color: img.ColorRgba8(200, 0, 0, 255));
    final drawing = await preparePicture(img.encodePng(seeThrough));
    expect((drawing.type, drawing.width, drawing.height), ('image/png', 1600, 533));
    final drawn = img.decodePng(drawing.bytes)!;
    expect((drawn.getPixel(400, 200).a, drawn.getPixel(1200, 200).a), (255, 0));

    final gif = img.encodeGif(img.Image(width: 2700, height: 8));
    expect((await preparePicture(gif)).bytes, same(gif));
  });

  test('VP8X dimensions fit exactly in the 30-byte header', () {
    final bytes = base64Decode(_pictures['webpAlpha']!).sublist(0, 30);
    expect(pictureSizeOf(bytes), (37, 21));
    bytes[29] = 1;
    expect(pictureSizeOf(bytes), (37, 65557));
  });

  test('small pictures and animations keep the original bytes', () async {
    for (final encoded in _pictures.values) {
      final bytes = base64Decode(encoded);
      expect((await preparePicture(bytes)).bytes, same(bytes));
    }
  });

  test('avatar, emoji and banner exports keep their dimensions and encoding', () async {
    final bytes = base64Decode(_pictures['png']!);
    final square = await squarePicture(bytes, size: 12);
    expect(pictureType(square), 'image/png');
    expect(pictureSizeOf(square), (12, 12));
    final emoji = await emojiPicture(bytes);
    expect(pictureType(emoji), 'image/png');
    expect(pictureSizeOf(emoji), (37, 37));
    final banner = await widePicture(bytes, width: 32, height: 18);
    expect(pictureType(banner), 'image/jpeg');
    expect(pictureSizeOf(banner), (32, 18));
  });

  test('clipboard BMP becomes opaque without changing the source', () async {
    final bytes = Uint8List(58);
    ByteData.sublistView(bytes)
      ..setUint16(0, 0x424d)
      ..setUint32(2, 58, Endian.little)
      ..setUint32(10, 54, Endian.little)
      ..setUint32(14, 40, Endian.little)
      ..setUint32(18, 1, Endian.little)
      ..setUint32(22, 1, Endian.little)
      ..setUint16(26, 1, Endian.little)
      ..setUint16(28, 32, Endian.little)
      ..setUint32(54, 0x12345600);
    final output = await preparePicture(bytes);
    expect(bytes.last, 0);
    expect(output.type, 'image/png');
    expect((output.width, output.height), (1, 1));
    final codec = await ui.instantiateImageCodec(output.bytes);
    final image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData();
    image.dispose();
    codec.dispose();
    expect(pixels!.buffer.asUint8List(), [0x56, 0x34, 0x12, 255]);
    await expectLater(preparePicture(Uint8List(4)), throwsA(isA<ApiException>()));
  });

  testWidgets('a ticket reads one attachment at a time and stops when full', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    final draft = TicketPictureDraft([
      for (var i = 0; i < maxTicketVideos; i++) ChatPicture('v$i', 1, 1, video: true),
      for (var i = 0; i < maxTicketPictures - 2; i++) ChatPicture('p$i', 1, 1),
    ]);
    final first = Completer<Uint8List>();
    var reads = 0;
    final pending = draft.add(context, [
      () => first.future,
      for (var i = 0; i < 10; i++)
        () async {
          reads++;
          return base64Decode(_pictures['gif']!);
        },
    ]);
    expect(reads, 0);
    first.complete(base64Decode(_pictures['png']!));
    await pending;
    expect(reads, 1);
    expect(draft.added.map((p) => p.type), ['image/png', 'image/gif']);
    expect(draft.adding, isFalse);
    draft.dispose();
  });

  testWidgets('closing a draft cancels queued reads', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final draft = TicketPictureDraft();
    final first = Completer<Uint8List>();
    var reads = 0;
    final pending = draft.add(tester.element(find.byType(SizedBox)), [
      () => first.future,
      () async {
        reads++;
        return Uint8List(0);
      },
    ]);
    draft.dispose();
    first.complete(base64Decode(_pictures['png']!));
    await pending;
    expect(reads, 0);
    expect(draft.added, isEmpty);
  });

  test('a ticket picture added or taken off while others upload', () async {
    OutgoingPicture picture(int n) => OutgoingPicture(Uint8List.fromList([n]), 'image/png', 1, 1);
    final api = _Uploads();
    final draft = TicketPictureDraft();
    draft.added.addAll([picture(1), picture(2)]);
    final sending = draft.upload(api, 'tickets');
    draft.added.addAll([picture(3), picture(4)]); // pasted
    draft.removeAdded(draft.added[1]);
    api.go.complete();
    expect((await sending).pictures, ['picture 1', 'picture 3', 'picture 4']);
    expect(api.sent, [1, 3, 4]);
    draft.dispose();
  });

  test('a PNG', () => expect(pictureSizeOf(base64Decode(_pictures['png']!)), (37, 21)));
  test('a GIF', () => expect(pictureSizeOf(base64Decode(_pictures['gif']!)), (37, 21)));
  test('a JPEG', () => expect(pictureSizeOf(base64Decode(_pictures['jpeg']!)), (37, 21)));
  test('a JPEG turned a quarter (Exif)', () => expect(pictureSizeOf(base64Decode(_pictures['jpegTurned']!)), (21, 37)));
  test('JPEG with Exif beyond the first 4 KiB in an offset view', () {
    final jpeg = base64Decode(_pictures['jpegTurned']!);
    final bytes = Uint8List.fromList([
      0, 0xff, 0xd8, 0xff, 0xe2, 0x10, 0x02, ...Uint8List(4096), ...jpeg.skip(2),
    ]);
    expect(pictureSizeOf(Uint8List.sublistView(bytes, 1)), (21, 37));
  });
  test('a WebP', () => expect(pictureSizeOf(base64Decode(_pictures['webpLossy']!)), (37, 21)));
  test('a lossless WebP', () => expect(pictureSizeOf(base64Decode(_pictures['webpLossless']!)), (37, 21)));
  test('a WebP with see-through parts', () => expect(pictureSizeOf(base64Decode(_pictures['webpAlpha']!)), (37, 21)));
  test('not a picture, or cut short', () {
    expect(pictureSizeOf(utf8.encode('hello there, not a picture')), isNull);
    for (final name in _pictures.keys) {
      final bytes = base64Decode(_pictures[name]!);
      for (final cut in [0, 3, 9, 15, 20, 26]) {
        expect(() => pictureSizeOf(bytes.sublist(0, cut)), returnsNormally, reason: '$name cut at $cut');
      }
    }
  });
}
