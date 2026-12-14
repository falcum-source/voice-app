// pictureSizeOf: a picture's width and height read from its header, so a link card's picture takes its place
// before it's decoded (it was 0 high for a frame or more, and the chat jumped when it scrolled into view).
import 'dart:convert';
import 'dart:typed_data';

import 'package:destinova/pictures.dart';
import 'package:flutter_test/flutter_test.dart';

// Tiny 37 x 21 pictures, made for this test.
const _pictures = {
  'png': 'iVBORw0KGgoAAAANSUhEUgAAACUAAAAVCAIAAABOhrD5AAAAJklEQVR4nGM8ISfHQEfARE/LRu0btW/UvlH7Ru0btW/UvlH7qAAAHhgBLsVnFNAAAAAASUVORK5CYII=',
  'gif': 'R0lGODdhJQAVAIEAAMgeHgAAAAAAAAAAACwAAAAAJQAVAEAILwABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqRJkgEBADs=',
  'jpeg': '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P/2wBDARESEhgVGC8aGi9jQjhCY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2P/wAARCAAVACUDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDHooorhPqAooooAKKKKACiiigAooooAKKKKAP/2Q==',
  'jpegTurned': '/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P/2wBDARESEhgVGC8aGi9jQjhCY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2P/wAARCAAVACUDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDHooorhPqAooooAKKKKACiiigAooooAKKKKAP/2Q==',
  'webpLossy': 'UklGRkgAAABXRUJQVlA4IDwAAAAwAwCdASolABUAPtFmrFCoJaQipWgBABoJZwDOsA8KmggAAP7qZf9VU9frW//jeP8l39u+yk8rGE8AAAA=',
  'webpLossless': 'UklGRh4AAABXRUJQVlA4TBEAAAAvJAAFAAdQjyLXo/+BiOh/AAA=',
  'webpAlpha': 'UklGRmwAAABXRUJQVlA4WAoAAAAQAAAAJAAAFAAAQUxQSAoAAAABB1DAiAhERP8DVlA4IDwAAAAwAwCdASolABUAPtFmrFCoJaQipWgBABoJZwDOsA8KmggAAP7qZf9VU9frW//jeP8l39u+yk8rGE8AAAA=',
};

void main() {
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
