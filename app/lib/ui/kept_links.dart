// What the links in chats looked like last time, kept on this device. A chat's newest messages are there in its first
// frame after the app starts, but the cards of the links in them had to come from the server first: each one was 0 high
// until then, and pushed everything above it up by a third of a phone's screen when it came.
//
// Of a link in a server its card is kept, with its picture's size, so it's there in the first frame too. (The messages
// themselves are kept there as readable as that.) Of one in a DM or a group chat nothing readable is written, only how
// much room it takes: no address, no words and no time, under a code nobody can make from an address without this
// sign-in's own key.
//
// It's a file beside the kept chats, deleted with them on signing out. One from another account, another version of the
// app or a damaged one is as good as none.
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../api.dart';
import '../chat.dart' show ChatCache;

/// A link as it was drawn last.
@immutable
class KeptLink {
  const KeptLink({this.card, this.picture, this.room, this.none = false});

  /// Only of a link in a server.
  final LinkPreview? card;

  /// Its picture's size, in pixels.
  final (int, int)? picture;

  /// How big its card was drawn where it could be [LinkRoom.within] wide.
  final LinkRoom? room;

  /// The server had no card for it.
  final bool none;
}

typedef LinkRoom = ({double within, double width, double height});

class KeptLinks {
  static const _most = 300, _longest = 4000;
  static const _for = Duration(days: 7); // a card the server didn't confirm since goes
  static const _version = 'links 1';
  static const _setting = 'chatCache.links'; // the website, which has no files; goes with its chats too
  @visibleForTesting
  static bool website = kIsWeb;

  // What's kept, as it's written: by address, or by code (which starts with #). The ones used last are at the end.
  final _rows = <String, String>{};
  String? _token, _server, _owner;
  Timer? _saving;

  /// Whether there's a place to keep them for who is signed in now. Reads them the first time: at once, as it's one small
  /// file, and only when a chat with a link opens, so starting the app doesn't wait for it.
  bool _open(Api api) {
    final token = api.token;
    if (token == null || ChatCache.files == null && (!website || ChatCache.prefs == null)) return false;
    if (token == _token && api.baseUrl == _server) return true;
    clear();
    _token = token;
    _server = api.baseUrl;
    final owner = _owner = _code('');
    final text = ChatCache.files?.readLinks() ?? (website ? ChatCache.prefs?.getString(_setting) : null);
    final lines = text?.split('\n') ?? const [];
    if (lines.firstOrNull != '$_version $owner') return true;
    var old = false;
    for (final line in lines.skip(1).take(_most)) {
      final at = line.indexOf('\t');
      if (at < 1) continue;
      final key = line.substring(0, at), row = line.substring(at + 1);
      // A card kept too long goes from the device too, not only when its link is looked at again.
      if (!key.startsWith('#') && !_recent(int.tryParse(_dated.firstMatch(row)?[1] ?? '') ?? 0)) {
        old = true;
      } else {
        _rows[key] = row;
      }
    }
    if (old) _save(api);
    return true;
  }

  static final _dated = RegExp(r'^\{"at":(\d+),');

  String _code(String of) =>
      '#${Hmac(sha256, utf8.encode(_token!)).convert(utf8.encode('$_server\n$of')).toString().substring(0, 24)}';
  // The same address takes other room as a GIF than as a card in a message.
  String _coded(String link, bool gif) => _code('${gif ? 'gif' : 'card'}\n$link');

  /// How [link] looked last time, or null.
  KeptLink? of(Api api, String link, {bool gif = false}) {
    if (!_open(api)) return null;
    for (final key in [link, _coded(link, gif)]) {
      final row = _rows.remove(key);
      if (row == null) continue;
      try {
        final kept = switch (jsonDecode(row)) {
          {'at': final int at, 'card': final Map<String, dynamic> card, 'picture': final Object? picture}
              when key == link && _recent(at) =>
            KeptLink(card: LinkPreview.fromJson(card), picture: _size(picture)),
          [0] => const KeptLink(none: true),
          [final num w, final num h] => KeptLink(picture: _size([w, h])),
          [final num w, final num h, final num within, final num width, final num height]
              when within > 0 && width >= 0 && height >= 0 =>
            KeptLink(
              picture: _size([w, h]),
              room: (within: within.toDouble(), width: width.toDouble(), height: height.toDouble()),
            ),
          _ => null,
        };
        if (kept == null) continue;
        _rows[key] = row; // used now
        return kept;
      } catch (_) {
        // Damaged: gone from the list.
      }
    }
    return null;
  }

  static bool _recent(int at) {
    final age = DateTime.now().millisecondsSinceEpoch - at;
    return age >= 0 && age < _for.inMilliseconds;
  }

  static (int, int)? _size(Object? value) => switch (value) {
    [final int w, final int h] when w > 0 && h > 0 => (w, h),
    _ => null,
  };

  /// [card] of a link in a server, as the server gave it now.
  void keepCard(Api api, String link, LinkPreview card, (int, int)? picture) {
    if (!_open(api) || link.length > 1000) return;
    _write(api, link, {
      'at': DateTime.now().millisecondsSinceEpoch,
      'card': card.toJson(),
      'picture': picture == null ? null : [picture.$1, picture.$2],
    });
  }

  /// How much room [link] took, wherever it was sent.
  void keepRoom(Api api, String link, {required bool gif, (int, int)? picture, LinkRoom? room}) {
    if (!_open(api) || picture == null && room == null) return;
    num round(double value) => (value * 100).round() / 100;
    _write(api, _coded(link, gif), [
      picture?.$1 ?? 0,
      picture?.$2 ?? 0,
      if (room != null) ...[round(room.within), round(room.width), round(room.height)],
    ]);
  }

  /// The server has no card for [link]. Only a GIF's link has room held for it all the same if that isn't known: one
  /// that isn't a GIF's just isn't kept, as many have none and would push out those that do.
  void keepNone(Api api, String link, {required bool gif}) {
    if (!_open(api)) return;
    gif ? _write(api, _coded(link, gif), const [0]) : _forget(api, _coded(link, gif));
  }

  /// The card of [link] isn't one to keep any more.
  void forgetCard(Api api, String link) {
    if (_open(api)) _forget(api, link);
  }

  void _forget(Api api, String key) {
    if (_rows.remove(key) != null) _save(api);
  }

  void _write(Api api, String key, Object value) {
    final row = jsonEncode(value);
    if (row.length > _longest) return _forget(api, key);
    final had = _rows.remove(key);
    _rows[key] = row;
    if (had == row) return;
    while (_rows.length > _most) {
      _rows.remove(_rows.keys.first);
    }
    _save(api);
  }

  void _save(Api api) {
    // Once for all the links of a chat, and not while it's still opening.
    _saving?.cancel();
    _saving = Timer(const Duration(seconds: 3), () {
      if (api.token != _token || api.baseUrl != _server) return; // signing out, and a card came after that began
      final text = [
        '$_version $_owner',
        for (final MapEntry(:key, :value) in _rows.entries) '$key\t$value',
      ].join('\n');
      final files = ChatCache.files;
      unawaited(files != null
          ? files.writeLinks(text)
          : ChatCache.prefs?.setString(_setting, text).catchError((Object _) => false));
    });
  }

  /// Forgets them: signed out. (The file goes with the chats.)
  void clear() {
    _saving?.cancel();
    _saving = null;
    _rows.clear();
    _token = _server = _owner = null;
  }
}

/// Says how much room [child] takes, and how wide it could have been, each time it's laid out.
class MeasuredRoom extends SingleChildRenderObjectWidget {
  const MeasuredRoom({super.key, required this.onRoom, required super.child});
  final void Function(LinkRoom room) onRoom;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasured(onRoom);
  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderMeasured).onRoom = onRoom;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onRoom);
  void Function(LinkRoom room) onRoom;

  @override
  void performLayout() {
    super.performLayout();
    onRoom((within: constraints.maxWidth, width: size.width, height: size.height));
  }
}

/// The [room] a link's card took last time, held for it until it's here. None in a window of another width: the card
/// would be of another height there.
class EmptyRoom extends StatelessWidget {
  const EmptyRoom(this.room, {super.key});
  final LinkRoom room;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => (box.maxWidth - room.within).abs() > 1
        ? const SizedBox.shrink()
        : Container(
            width: room.width,
            height: room.height,
            padding: const EdgeInsets.only(top: 6),
            child: DecoratedBox(
              decoration: BoxDecoration(color: const Color(0x3D000000), borderRadius: BorderRadius.circular(8)), // as the card's
            ),
          ),
  );
}
