import 'package:destinova/cops_crosshair.dart';
import 'package:destinova/ui/crosshair_card.dart';
import 'package:flutter/widgets.dart';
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

  test('is drawn at the size the game shows it, not enlarged', () {
    // Size 27%, gap 16, length 20, thickness 6, outline 2; square dot, size 6, outline 2: on a 1080p screen the game
    // draws arms about 5 by 2 pixels, 4 apart.
    final c = CopsCrosshair.parse(
      'BGgEuqcQpM6hqJgcscACXM92JLFLiw0aDVTKDL7z2A3SNVFOIOIk2rVokYq093goj6JZiZ3CVkvpsnzDF1Z81MjH5AgkK',
    )!;
    expect(crosshairGameScale(const Size(1920, 1080)), 1);
    final shape = CrosshairShape(c, const Size(260, 170), scale: 1);
    final [up, down, left, right] = shape.arms;
    expect((up.width, up.height), (2, 5));
    expect((left.width, left.height), (5, 2));
    expect((down.top - up.bottom, right.left - left.right), (4, 4));
    expect(up.center.dx, 130);
    expect(left.center.dy, 85);
    expect((shape.dot!.width, shape.outline, shape.dotOutline), (2, 1, 1));

    // A phone (390 wide, 3 screen pixels each): smaller still, but in whole screen pixels and never thinner than one.
    final scale = crosshairGameScale(const Size(844, 390));
    expect(scale, closeTo(.361, .001));
    final phone = CrosshairShape(c, const Size(260, 170), scale: scale, pixelRatio: 3);
    expect(phone.arms.first.width * 3, closeTo(2, 1e-9));
    expect(phone.arms.first.height * 3, closeTo(6, 1e-9));
    expect(phone.outline * 3, closeTo(1, 1e-9));

    // A huge one is still made to fit the picture.
    final big = CopsCrosshair.fromSettings([...c.settings]..[4] = 4.0)!;
    final fitted = CrosshairShape(big, const Size(260, 170), scale: 2);
    expect(fitted.arms.first.top - fitted.outline, greaterThanOrEqualTo(0));
  });

  test('other text is not a crosshair', () {
    expect(isCrosshairCode('hello'), isFalse);
    expect(isCrosshairCode('a' * 80), isFalse);
    expect(isCrosshairCode(falcum.substring(0, 60)), isFalse);
    expect(isCrosshairCode('$falcum x'), isFalse);
    expect(isCrosshairCode(falcum), isTrue);
  });
}
