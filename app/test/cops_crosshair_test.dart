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
    expect(c.settings, hasLength(31));
    expect(c.color, 0xFF00FF00); // green
    expect(c.outlineColor, 0xFF000000);
    expect(c.thickness, 2);
    final n = CopsCrosshair.parse(' $niko\n')!;
    expect(n.color, 0xFF24FF89);
  });

  test('other text is not a crosshair', () {
    expect(isCrosshairCode('hello'), isFalse);
    expect(isCrosshairCode('a' * 80), isFalse);
    expect(isCrosshairCode(falcum.substring(0, 60)), isFalse);
    expect(isCrosshairCode('$falcum x'), isFalse);
    expect(isCrosshairCode(falcum), isTrue);
  });
}
