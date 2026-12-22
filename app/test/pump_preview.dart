import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Wait for the first frame or the link fallback without advancing the fake
/// scroll timer. On the web the decoder runs outside the fake clock, but its
/// image listener still needs pumps. Awaiting just precacheImage can deadlock.
Future<void> pumpPreview(WidgetTester tester, ImageProvider provider, {bool allowFailure = false}) async {
  final image = find.byType(Image);
  if (!kIsWeb) {
    await tester.runAsync(
      () => precacheImage(provider, tester.element(image.first), onError: allowFailure ? (_, _) {} : null),
    );
    return;
  }
  for (var i = 0; i < 150; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 16)));
    await tester.pump();
    if (allowFailure && image.evaluate().isEmpty) return;
    if (tester.widgetList<RawImage>(find.byType(RawImage)).any((r) => r.image != null)) return;
  }
  fail('No frame or error from the image decoder.');
}
