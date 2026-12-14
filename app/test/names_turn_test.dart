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
}
