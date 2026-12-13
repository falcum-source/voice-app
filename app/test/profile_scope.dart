import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart' show AppState;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProfileState extends Fake implements AppState {
  @override
  Null get shop => null;

  @override
  int streakOf(String userId) => 0;
}

Widget profileScope(Widget child) => AppScope(state: _ProfileState(), child: child);
