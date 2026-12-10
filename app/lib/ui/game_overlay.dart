// The Windows app's in-game overlay (windows/runner/overlay.cpp): who's in your voice call, in a corner of the screen
// over the game, with the green ring on whoever is talking and the muted and deafened marks. It's a see-through window
// of its own that clicks go through, shown while you're in a call and a game (or anything full screen) is in front;
// never over the app itself. Games in exclusive full screen draw over every window: it shows over borderless or
// windowed ones. It's kept out of shared screens and recordings. Settings → Voice & audio → In-game overlay; kept on
// this device only.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../avatars.dart';
import '../desktop.dart';
import '../voice.dart';
import 'theme.dart';

enum OverlayCorner {
  topLeft('Top left'),
  topRight('Top right'),
  bottomLeft('Bottom left'),
  bottomRight('Bottom right');

  const OverlayCorner(this.label);
  final String label;
}

enum OverlaySize {
  small('Small', .8),
  normal('Normal', 1),
  large('Large', 1.25);

  const OverlaySize(this.label, this.scale);
  final String label;
  final double scale;
}

class GameOverlay extends ChangeNotifier {
  GameOverlay._();
  static final instance = GameOverlay._();

  /// Only the Windows app has it.
  static bool get available => Desktop.available;

  SharedPreferences? _prefs;
  VoiceController? _voice;

  bool get on => _prefs?.getBool('overlayOn') ?? true;
  OverlayCorner get corner => OverlayCorner.values.asNameMap()[_prefs?.getString('overlayCorner')] ?? OverlayCorner.topLeft;
  OverlaySize get size => OverlaySize.values.asNameMap()[_prefs?.getString('overlaySize')] ?? OverlaySize.normal;

  /// Only the people talking, not everyone in the call.
  bool get onlyTalking => _prefs?.getBool('overlayOnlyTalking') ?? false;

  /// Only over games and other full screen windows (off: over any app but this one).
  bool get onlyFullScreen => _prefs?.getBool('overlayOnlyFullScreen') ?? true;

  /// How see-through it is, 0.3 to 1.
  double get opacity => _prefs?.getDouble('overlayOpacity') ?? .9;

  Future<void> setOn(bool value) => _save(() => _prefs?.setBool('overlayOn', value));
  Future<void> setCorner(OverlayCorner value) => _save(() => _prefs?.setString('overlayCorner', value.name));
  Future<void> setSize(OverlaySize value) => _save(() => _prefs?.setString('overlaySize', value.name));
  Future<void> setOnlyTalking(bool value) => _save(() => _prefs?.setBool('overlayOnlyTalking', value));
  Future<void> setOnlyFullScreen(bool value) => _save(() => _prefs?.setBool('overlayOnlyFullScreen', value));
  Future<void> setOpacity(double value) => _save(() => _prefs?.setDouble('overlayOpacity', value));

  Future<void> _save(Future<bool>? Function() write) async {
    final saving = write();
    notifyListeners();
    _push();
    await saving;
  }

  /// Starts following [voice]; once, when the app opens.
  void start(SharedPreferences prefs, VoiceController voice) {
    if (!available || _voice != null) return;
    _prefs = prefs;
    _voice = voice;
    voice.addListener(_push);
    voice.speakers.addListener(_push);
    _push();
  }

  String? _sent; // what the overlay was last told, so the same isn't sent again on every speaker change
  final _pictureKeys = <String, String>{}; // the picture sent for each person (by name)
  final _watched = <String, (ValueListenable<Uint8List?>, VoidCallback)>{};

  void _push() {
    final voice = _voice;
    if (voice == null) return;
    final members = voice.connected ? voice.members : const <VoiceMember>[];
    final active = on && members.isNotEmpty;
    _watchPictures(active ? members : const []);
    final rows = [
      if (active)
        for (final m in members)
          {
            'name': m.name,
            'picture': _pictureKeys[m.name.toLowerCase()] ?? '',
            'color': Avatar.colorFor(m.name).toARGB32(),
            'speaking': m.speaking,
            'muted': m.muted,
            'deafened': m.deafened,
            'you': m.isYou,
          },
    ];
    final args = {
      'on': active,
      'corner': corner.index,
      'size': size.scale,
      'opacity': opacity,
      'onlyTalking': onlyTalking,
      'onlyFullScreen': onlyFullScreen,
      'title': active ? voice.roomName ?? '' : '',
      'members': rows,
    };
    final said = args.toString();
    if (said == _sent) return;
    _sent = said;
    unawaited(Desktop.updateOverlay(args));
  }

  /// Follows the profile pictures of the people in the call (and stops following those who left): each is sent to
  /// the overlay (small, as plain pixels) once it's loaded or changed.
  void _watchPictures(List<VoiceMember> members) {
    final names = {for (final m in members) m.name.toLowerCase(): m.name};
    for (final gone in _watched.keys.where((k) => !names.containsKey(k)).toList()) {
      final (picture, listener) = _watched.remove(gone)!;
      picture.removeListener(listener);
    }
    names.forEach((key, name) {
      if (_watched.containsKey(key)) return;
      final picture = Avatars.instance.of(name);
      void changed() => unawaited(_sendPicture(key, picture.value));
      _watched[key] = (picture, changed);
      picture.addListener(changed);
      changed();
    });
  }

  Future<void> _sendPicture(String name, Uint8List? bytes) async {
    if (bytes == null) return;
    final key = '$name#${identityHashCode(bytes)}';
    if (_pictureKeys[name] == key) return;
    try {
      // Pictures are square (avatars.dart); a moving one shows its first frame.
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 96, targetHeight: 96);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      final (width, height) = (image.width, image.height);
      image.dispose();
      codec.dispose();
      if (pixels == null) return;
      await Desktop.overlayPicture(key, width, height, pixels.buffer.asUint8List());
      _pictureKeys[name] = key;
      _sent = null; // the rows name the new picture
      _push();
    } catch (e) {
      debugPrint('Overlay picture for $name: $e');
    }
  }
}
