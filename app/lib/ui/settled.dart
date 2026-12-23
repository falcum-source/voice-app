// What a future gave once it finished, so a FutureBuilder made again for it (a chat row scrolled back into view)
// shows the value in its first frame. Without this, FutureBuilder always starts empty, even for a future that finished
// long ago: a link card or GIF was drawn 0 high for a frame and then at full size, which shifted the whole chat list
// (stutter when scrolling back down, or when older messages came in).

import 'package:flutter/widgets.dart';

final _values = Expando<Object>('settled');

/// Remembers [future]'s value once it has one (not null). Call it once, where the future is made and kept.
Future<T> keepSettled<T>(Future<T> future) {
  future.then((value) {
    if (value != null) _values[future] = value;
  }, onError: (Object _) {});
  return future;
}

/// A future that has [value] already, for [settledValue] too.
Future<T> settledWith<T>(T value) {
  final future = Future<T>.value(value);
  if (value != null) _values[future] = value;
  return future;
}

/// [future]'s value if it has finished (and was kept with [keepSettled]); null otherwise. For `initialData`.
T? settledValue<T>(Future<T> future) => _values[future] as T?;

/// A FutureBuilder that starts with [future]'s value when it already has one (see [settledValue]).
FutureBuilder<T> settledBuilder<T>(Future<T> future, {required AsyncWidgetBuilder<T> builder}) =>
    FutureBuilder<T>(future: future, initialData: settledValue(future), builder: builder);
