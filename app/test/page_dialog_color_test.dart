import 'package:destinova/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a page in a dialog follows the look but always covers what is behind', (tester) async {
    final look = Appearance.instance;
    final original = (look.frosted, look.glassLevel, accent);
    addTearDown(() {
      look.setFrosted(original.$1);
      look.setGlassLevel(original.$2);
      accent = original.$3;
    });
    look.setFrosted(true);
    for (final level in [0.0, .5, 1.0]) {
      look.setGlassLevel(level);
      for (final color in [Colors.red, Colors.blue, Colors.white]) {
        accent = color;
        expect(pageDialogColor.a, inInclusiveRange(.86, .97));
        expect(pageDialogColor.computeLuminance(), lessThan(.04)); // White words stay readable.
      }
    }
    accent = Colors.red;
    expect(pageDialogColor.r, greaterThan(pageDialogColor.b));
    accent = Colors.blue;
    expect(pageDialogColor.b, greaterThan(pageDialogColor.r));
    look.setGlassLevel(0);
    final dark = pageDialogColor.a;
    look.setGlassLevel(1);
    expect(pageDialogColor.a, lessThan(dark));
    look.setFrosted(false);
    expect(pageDialogColor, panelColor);
  });
}
