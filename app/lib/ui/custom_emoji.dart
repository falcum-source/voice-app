// Custom emojis: a server's own (:name: in its server) and anyone's own or a server's anywhere (<:name:id>), shown as
// their pictures; holding one (touch) or right-clicking it (mouse) in a message saves it to your emojis. And servers'
// icons.
import 'dart:async';

import 'package:flutter/foundation.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../avatars.dart' show isGif, stillOf, stillReady;
import '../media_budget.dart';
import '../main.dart' show AppScope;
import '../picture_cache.dart';
import 'theme.dart';
import 'window_active.dart';
import 'settled.dart';
import 'small_picture.dart';

/// Roles, custom emoji, servers and folders share one budget. Animated
/// files can fill it long before the 300 entry limit.
final iconPictures = IconPictureCache(maxBytes: downloadBytes, budget: retainedMedia);

/// An icon (a server's, a role's, a folder's, a custom emoji) from this device if it was kept, else fetched and kept.
Future<Uint8List?> keptIcon(String server, String key, Future<Uint8List?> Function() fetch) async {
  final kept = await cachedPicture(server, 'icon:$key');
  if (kept != null) return kept.$1;
  final bytes = await fetch();
  if (bytes != null && bytes.isNotEmpty) unawaited(cachePicture(server, 'icon:$key', bytes));
  return bytes;
}

class IconPictureCache {
  IconPictureCache({required this.maxBytes, this.budget});
  final int? maxBytes;
  final MediaBudget? budget;
  final _pictures = <(String?, String), Future<Uint8List?>>{};
  final _sizes = <(String?, String), int>{};
  int _bytes = 0;
  bool _constrained = false;

  int get keptBytes => _bytes;

  void setConstrained(bool value) {
    _constrained = value;
    _trim();
  }

  int _generation = 0;
  void clear() {
    _generation++;
    forgetDownloads();
  }

  /// Trimming memory keeps the current session's mounted icons intact.
  void forgetDownloads() {
    budget?.clear(this);
    _pictures.clear();
    _sizes.clear();
    _bytes = 0;
  }

  /// [server]: the picture is also kept on this device under [key] (which must change when the picture does), so it
  /// shows at once the next time the app opens instead of downloading again.
  Future<Uint8List?> load(String key, Future<Uint8List?> Function() fetch, {String? server}) {
    final id = (server, key);
    final had = _pictures.remove(id);
    final picture = had ??
        keepSettled((server == null ? fetch() : keptIcon(server, key, fetch)).catchError((Object _) => null));
    _pictures[id] = picture;
    if (had != null) {
      budget?.touch(this, id);
    } else {
      picture.then((bytes) {
        // A download can finish after memory pressure or a new request.
        if (!identical(_pictures[id], picture)) return;
        final limit = _budget;
        if (bytes == null || (limit != null && bytes.length > limit)) {
          _pictures.remove(id);
        } else {
          _sizes[id] = bytes.length;
          _bytes += bytes.length;
          budget?.keep(this, id, bytes, () => _remove(id));
          _trim();
        }
      });
    }
    _trim();
    return picture;
  }

  int? get _budget => _constrained ? 4 << 20 : maxBytes;

  void _remove((String?, String) id) {
    _pictures.remove(id);
    _bytes -= _sizes.remove(id) ?? 0;
  }

  void _trim() {
    final limit = _budget;
    while (_pictures.length > 300 || (limit != null && _bytes > limit)) {
      final oldest = _pictures.keys.first;
      budget?.remove(this, oldest);
      _remove(oldest);
    }
  }
}

/// Keep the request on the mounted icon. Even when other downloads fill the
/// cache, rebuilding a side bar must not refetch every large icon on screen.
Widget iconPicture(
  Api api,
  String id,
  Future<Uint8List?> Function() fetch, {
  required AsyncWidgetBuilder<Uint8List?> builder,
}) => _MountedIcon(
  key: ValueKey((api, api.baseUrl, id, iconPictures._generation)),
  load: () => iconPictures.load(id, fetch, server: api.baseUrl),
  builder: builder,
);

class _MountedIcon extends StatefulWidget {
  const _MountedIcon({required super.key, required this.load, required this.builder});
  final Future<Uint8List?> Function() load;
  final AsyncWidgetBuilder<Uint8List?> builder;

  @override
  State<_MountedIcon> createState() => _MountedIconState();
}

class _MountedIconState extends State<_MountedIcon> {
  Future<Uint8List?>? _file;

  @override
  Widget build(BuildContext context) {
    final file = _file ??= widget.load();
    return settledBuilder(
      file,
      builder: (context, result) {
        if (result.connectionState == ConnectionState.done && !result.hasData) _file = null;
        return widget.builder(context, result);
      },
    );
  }
}

/// A custom emoji in words: <:name:id> (anywhere) or :name: (a server's own, in its server).
final _anyCustomEmoji = RegExp(r'<:[A-Za-z0-9_]{2,32}:[A-Za-z0-9-]{8,64}>|:[A-Za-z0-9_]{2,32}:');

/// The custom emoji written [code]: <:name:id>, or :name: one of [group]'s own. Null for anything else.
CustomEmoji? customEmojiFor(String code, Group? group) => CustomEmoji.fromToken(code) ?? group?.emoji(code);

/// [text] with each <:name:id> as :name:, for where pictures can't show (previews, notifications, copying).
String customEmojisAsNames(String text) => text.replaceAllMapped(CustomEmoji.tokenPattern, (m) => ':${m[1]}:');

/// A custom emoji's picture, [size] square. With [savable], holding it or right-clicking it offers to save it.
class CustomEmojiImage extends StatelessWidget {
  const CustomEmojiImage(this.emoji, {super.key, this.size = 22, this.savable = false, this.onlyMovesWhenPlaying = false});
  final CustomEmoji emoji;
  final double size;
  final bool savable;

  /// A moving one (GIF) shows its first frame unless [GifsPlay] says to play, e.g. in the DM list, where it moved all
  /// the time and redrew the whole window at its frame rate while the app sat open.
  final bool onlyMovesWhenPlaying;

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    final picture = SizedBox.square(
      dimension: size,
      child: iconPicture(
        api, 'emoji:${emoji.id}', () => api.emojiImage(emoji.id),
        // One that was deleted shows its name.
        builder: (context, got) => got.data != null
            ? _picture(context, got.data!)
            : got.connectionState == ConnectionState.done
            ? FittedBox(
                child: Text(emoji.code, style: const TextStyle(color: mutedText)),
              )
            : const SizedBox.shrink(),
      ),
    );
    // The name shows on hover. Holding a savable one opens its menu: the tooltip (which would also show on a hold,
    // on phones) sits outside, so the menu's hold comes first.
    return Tooltip(
      message: emoji.code,
      child: !savable
          ? picture
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPressStart: (d) => showEmojiMenu(context, emoji, d.globalPosition),
              onSecondaryTapUp: (d) => showEmojiMenu(context, emoji, d.globalPosition),
              child: picture,
            ),
    );
  }

  Widget _picture(BuildContext context, Uint8List bytes) {
    // Decoded at the size it's shown: one made from a GIF can be far bigger.
    Widget image(Uint8List bytes) => Image(
      image: smallPicture(context, bytes, size, cover: false),
      fit: BoxFit.contain,
      gaplessPlayback: true,
    );
    if (!isGif(bytes)) return image(bytes);
    if (!onlyMovesWhenPlaying || GifsPlay.of(context)) {
      return WhileActive(stillWhileScrolling: mobilePictures, child: RepaintBoundary(child: image(bytes)));
    }
    final still = stillReady(bytes);
    if (still != null) return image(still);
    return FutureBuilder(
      future: stillOf(bytes),
      builder: (context, s) => s.hasData ? image(s.data!) : const SizedBox.shrink(),
    );
  }
}

/// What you can do with a custom emoji you see: save it to your emojis (to use anywhere), or favourite it.
Future<void> showEmojiMenu(BuildContext context, CustomEmoji emoji, Offset at) async {
  final state = AppScope.of(context);
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final saved = state.myEmojis.has(emoji);
  final favourite = state.isFavoriteEmoji(emoji.token);
  final choice = await showMenu<String>(
    popUpAnimationStyle: popupMotion(context),
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      PopupMenuItem(
        enabled: false,
        child: Row(
          children: [
            CustomEmojiImage(emoji, size: 32),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                emoji.code,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
      PopupMenuItem(
        value: 'save',
        enabled: !saved,
        child: ListTile(
          leading: Icon(saved ? Icons.check : Icons.add_reaction_outlined),
          title: Text(saved ? 'In your emojis' : 'Save to my emojis'),
        ),
      ),
      PopupMenuItem(
        value: 'favourite',
        child: ListTile(
          leading: Icon(favourite ? Icons.star_rounded : Icons.star_border_rounded),
          title: Text(favourite ? 'Take off favourites' : 'Add to favourites'),
        ),
      ),
    ],
  );
  if (!context.mounted) return;
  try {
    if (choice == 'save') {
      final (emojis, got) = await state.api.saveEmoji(emoji);
      state.setMyEmojis(emojis);
      if (context.mounted) showMessage(context, 'Saved ${got.code} to your emojis');
    } else if (choice == 'favourite') {
      final added = state.toggleFavoriteEmoji(emoji.token);
      showMessage(context, added ? 'Added to your favourite emojis' : 'Taken off your favourite emojis');
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// An emoji: a regular one as text, or a custom one (<:name:id>, or :name: one of [group]'s own) as its picture.
class EmojiGlyph extends StatelessWidget {
  const EmojiGlyph(this.code, {super.key, this.size = 22, this.group, this.savable = false});
  final String code;
  final double size;
  final Group? group;
  final bool savable;

  @override
  Widget build(BuildContext context) {
    final custom = customEmojiFor(code, group);
    if (custom != null) return CustomEmojiImage(custom, size: size * 1.15, savable: savable);
    return Text(code, style: TextStyle(fontSize: size));
  }
}

/// [text] with its custom emojis (<:name:id>, and [group]'s own as :name:) as their pictures, [size] high, which can
/// be saved by holding or right-clicking them (unless [savable] is false, e.g. in a list tile with its own menu);
/// [plain] makes the spans of the words between them.
List<InlineSpan> withCustomEmojis(
  String text,
  Group? group,
  double size, {
  InlineSpan Function(String words)? plain,
  bool savable = true,
  bool onlyMovesWhenPlaying = false,
}) {
  final words = plain ?? (String w) => TextSpan(text: w);
  if ((group == null || group.emojis.isEmpty) && !text.contains('<:')) return [words(text)];
  final spans = <InlineSpan>[];
  var at = 0;
  for (final match in _anyCustomEmoji.allMatches(text)) {
    final emoji = customEmojiFor(match[0]!, group);
    if (emoji == null) continue;
    if (match.start > at) spans.add(words(text.substring(at, match.start)));
    spans.add(
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: CustomEmojiImage(emoji, size: size, savable: savable, onlyMovesWhenPlaying: onlyMovesWhenPlaying),
        ),
      ),
    );
    at = match.end;
  }
  if (at < text.length) spans.add(words(text.substring(at)));
  return spans;
}

/// [text] without its custom emojis, and how many there were.
(String, int) withoutCustomEmojis(String text, Group? group) {
  if ((group == null || group.emojis.isEmpty) && !text.contains('<:')) return (text, 0);
  var count = 0;
  final rest = text.replaceAllMapped(_anyCustomEmoji, (m) {
    if (customEmojiFor(m[0]!, group) == null) return m[0]!;
    count++;
    return ' ';
  });
  return (rest, count);
}

/// A server's picture: its icon, or its initials without one. [picture] shows a new icon before it's saved.
class ServerAvatar extends StatelessWidget {
  const ServerAvatar(this.id, this.name, {super.key, this.icon, this.size = 40, this.picture, this.square = false});
  final String id;
  final String name;

  /// Square with rounded corners instead of round (as on invite cards).
  final bool square;

  /// The icon's version (null: none).
  final String? icon;
  final double size;
  final Uint8List? picture;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * .26);
    final Widget initials = square
        ? Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Avatar.colorFor(name), borderRadius: radius),
            child: Text(
              _initialsOf(name),
              style: TextStyle(fontSize: size * 0.34, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          )
        : Avatar(name, size: size, group: true);
    Widget clip(Widget child) => square ? ClipRRect(borderRadius: radius, child: child) : ClipOval(child: child);
    // Centred at [size] square, so a parent forcing another width or height can't stretch it.
    Widget show(Uint8List bytes) => Align(
      widthFactor: 1,
      heightFactor: 1,
      child: SizedBox.square(
      dimension: size,
      child: Padding(
        padding: EdgeInsets.all(square ? 0 : 2),
        child: clip(
          WhileActive(
            child: Image(
              image: smallPicture(context, bytes, size),
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
          ),
        ),
      ),
    ),
    );
    if (picture != null) return show(picture!);
    final version = icon;
    if (version == null) return initials;
    final api = AppScope.of(context).api;
    return iconPicture(
      api, 'server:$id:$version', () => api.groupIcon(id),
      builder: (context, got) => got.data == null ? initials : show(got.data!),
    );
  }
}

/// The picture you chose for one of your server folders (see server_folders.dart), [size] square with rounded
/// corners (or [round]); [fallback] while it loads or if it can't.
class FolderPicture extends StatelessWidget {
  const FolderPicture(
    this.folderId,
    this.version, {
    super.key,
    this.size = 48,
    this.round = false,
    required this.fallback,
  });
  final String folderId;
  final String version;
  final double size;
  final bool round;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    return iconPicture(
      api, 'folder:$folderId:$version', () => api.folderPicture(folderId),
      builder: (context, got) => got.data == null
          ? fallback
          : ClipRRect(
              borderRadius: BorderRadius.circular(round ? size / 2 : size / 3),
              child: WhileActive(
                child: Image(
                  image: smallPicture(context, got.data!, size),
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
              ),
            ),
    );
  }
}

/// A server's initials, as its round picture shows them (the first two letters, in capitals).
String _initialsOf(String name) {
  final shown = name.trim();
  return shown.isEmpty ? '?' : shown.characters.take(2).toString().toUpperCase();
}
