import 'package:flutter/widgets.dart';

/// For a page whose work is lost when it closes (a story being made, a server's onboarding being changed). What opens
/// by itself, like Play when COM finds a match, leaves such a page open.
mixin UnsavedWork<T extends StatefulWidget> on State<T> {
  static int _pages = 0;
  static bool get open => _pages > 0;

  @override
  void initState() {
    super.initState();
    _pages++;
  }

  @override
  void dispose() {
    _pages--;
    super.dispose();
  }
}
