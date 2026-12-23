import 'dart:async';

final _waiting = <String, (Timer, void Function())>{};

/// Saves a slider's choice a moment after it last moved, not at every step of the drag (what it changes does so at
/// once): each save writes the settings file. [save] reads the choice itself, so what's saved is where it ended.
void saveSoon(String key, void Function() save) {
  dropSoon(key);
  _waiting[key] = (
    Timer(const Duration(milliseconds: 300), () {
      _waiting.remove(key);
      save();
    }),
    save,
  );
}

/// Drops a save still waiting, so it can't bring back a choice that was just reset.
void dropSoon(String key) => _waiting.remove(key)?.$1.cancel();

/// Saves what is still waiting now: the app is about to close.
void saveWaiting() {
  for (final key in [..._waiting.keys]) {
    final (timer, save) = _waiting.remove(key)!;
    timer.cancel();
    save();
  }
}
