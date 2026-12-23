import 'package:destinova/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('namesTurn only goes up when a shown name or name font really changed', () {
    learnNames({'username': 'turn-a', 'displayName': 'Anna'});
    final first = namesTurn;
    learnNames([
      {'username': 'turn-a', 'displayName': 'Anna'},
    ]);
    expect(namesTurn, first, reason: 'the same name again');
    learnNames({'username': 'turn-a', 'displayName': 'Anne'});
    expect(namesTurn, first + 1);
    learnNames({'username': 'turn-a', 'displayName': 'Anne', 'nameFont': 'serif'});
    expect(namesTurn, first + 2);
    learnNames({'username': 'turn-a'});
    expect(namesTurn, first + 4, reason: 'name and font both gone');
    learnNames({'username': 'turn-a'});
    expect(namesTurn, first + 4);
  });

  test('a page kept on the device names only those the server has not named yet', () {
    final turn = namesTurn;
    learnKeptNames({
      'reads': [
        {'username': 'kept-a#0001', 'seq': 3},
      ],
      'messages': [
        {'username': 'kept-a#0001', 'displayName': 'Anna', 'nameFont': 'serif'},
        {'username': 'kept-b#0002'},
      ],
    });
    expect(shownName('kept-a#0001'), 'Anna');
    expect(nameFontOf('kept-a#0001'), 'serif');
    expect(shownName('kept-b#0002'), 'kept-b');
    expect(namesTurn, turn, reason: 'nothing on screen shows them yet');

    // The server says the same, then something else, then that they have none any more: that's newer each time.
    learnNames({'username': 'kept-a#0001', 'displayName': 'Anna', 'nameFont': 'serif'});
    expect(namesTurn, turn);
    learnNames({'username': 'kept-a#0001', 'displayName': 'Anne'});
    expect(namesTurn, turn + 2);
    learnKeptNames({'username': 'kept-a#0001', 'displayName': 'Anna', 'nameFont': 'serif'});
    expect(shownName('kept-a#0001'), 'Anne');
    expect(nameFontOf('kept-a#0001'), isNull);
    learnNames({'username': 'kept-a#0001'});
    learnNames({'username': 'kept-b#0002'});
    for (final name in ['kept-a', 'kept-b']) {
      learnKeptNames({'username': '$name#0001', 'displayName': 'Old'});
      learnKeptNames({'username': '$name#0002', 'displayName': 'Old'});
    }
    expect(displayNameOf('kept-a#0001'), isNull);
    expect(displayNameOf('kept-b#0002'), isNull);

    // Theirs from the kept page, until the server says they took it away.
    learnKeptNames({'username': 'kept-c#0003', 'displayName': 'Carol'});
    final now = namesTurn;
    learnNames({'username': 'kept-c#0003'});
    expect(shownName('kept-c#0003'), 'kept-c');
    expect(namesTurn, now + 1);
  });
}
