import 'package:destinova/cops_crosshair.dart';
import 'package:destinova/ui/crosshair_card.dart';
import 'package:flutter_test/flutter_test.dart';

// Codes shared online (Falcum's and three pro players').
const falcum =
    'EWi4W2vKQ9JOq5k6Q6ane3xOoD7IwrkQ9STCCTtgLbpJxFF8T9aHm5ES2cQ5tDSb2mwxLtV5HkBZ1KMRRgJ8N4HdkvXlRO39LhCTo';
const niko =
    '1FKSgk6xpyFSW6Jx4N3INyljj4O82gwmPswMK0acWO47DkcogUg0tHtm8fAQb1trxVJyn01fnla1mrDWu4weIln13rLWaqHL52y2nxMxDGZediC';

void main() {
  test('reads a Critical Ops crosshair code', () {
    final c = CopsCrosshair.parse(falcum)!;
    expect(c.color, 0xFF00FF00); // green
    expect(c.outlineColor, 0xFF000000);
    expect((c.gap, c.length, c.thickness), (7, 5, 5));
    final n = CopsCrosshair.parse(' $niko\n')!;
    expect(n.color, 0xFF24FF89);
  });

  test('reads the sliders as the game shows them (1.90, some colour slots empty)', () {
    // Size 27%, gap 16, length 20, thickness 6, outline 2; dot on: square, size 6, outline 2; no custom colour.
    final c = CopsCrosshair.parse(
      'BGgEuqcQpM6hqJgcscACXM92JLFLiw0aDVTKDL7z2A3SNVFOIOIk2rVokYq093goj6JZiZ3CVkvpsnzDF1Z81MjH5AgkK',
    )!;
    expect(c.size, closeTo(.27, .001));
    expect((c.gap, c.length, c.thickness, c.outline), (16, 20, 6, 2));
    expect((c.dot, c.roundDot, c.dotSize, c.dotOutline), (true, false, 6, 2));
    expect(c.color, 0xFFFFFFFF);
    // Only the length changed: 43.
    expect(
      CopsCrosshair.parse(
        'BGgEuqcQpM6hqJgcscACXNvnmjQrvVchllB1CGt5MhMJwBtJboC8GX9zqTzFii93EzRpNz3ErTsbsdASck7JRMJmnIlX6',
      )!.length,
      43,
    );
  });

  test('reads a custom colour (1.90)', () {
    // Custom crosshair colour on: arms #4D3DFF at 100%.
    final c = CopsCrosshair.parse(
      '3W8jehFsLpDdupvQ2upaEOQ1CDofEdVyHhSnSV20CWmYHGlwQGx2YNEqhcmUJYa32tZSIjPyrViedqhGA6Z8VExVOLcJ5jEJQ4hc',
    )!;
    expect(c.color, 0xFF4D3DFF);
    expect(c.outlineColor, 0xFF000000);
  });

  test('other text is not a crosshair', () {
    expect(isCrosshairCode('hello'), isFalse);
    expect(isCrosshairCode('a' * 80), isFalse);
    expect(isCrosshairCode(falcum.substring(0, 60)), isFalse);
    expect(isCrosshairCode('$falcum x'), isFalse);
    expect(isCrosshairCode(falcum), isTrue);
  });
}
