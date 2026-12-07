// A server's own emojis, shown as their pictures wherever :name: appears in that server, and servers' icons.
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart' show AppScope;
import 'theme.dart';
import 'window_active.dart';

/// Pictures fetched so far: each is fetched once however often it shows. A failed one is tried again next time.
final _pictures = <String, Future<Uint8List?>>{};
Future<Uint8List?> _cached(String key, Future<Uint8List?> Function() fetch) => _pictures.putIfAbsent(
  key,
  () => fetch().catchError((Object _) {
    _pictures.remove(key);
    return null;
  }),
);

/// :name: in words.
final customEmojiCode = RegExp(r':[A-Za-z0-9_]{2,32}:');

/// A server emoji's picture, [size] square.
class CustomEmojiImage extends StatelessWidget {
  const CustomEmojiImage(this.emoji, {super.key, this.size = 22});
  final CustomEmoji emoji;
  final double size;

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    return Tooltip(
      message: emoji.code,
      child: SizedBox.square(
        dimension: size,
        child: FutureBuilder(
          future: _cached('emoji:${emoji.id}', () => api.emojiImage(emoji.id)),
          builder: (context, got) =>
              got.data == null
                ? const SizedBox.shrink()
                : WhileActive(child: Image.memory(got.data!, fit: BoxFit.contain, gaplessPlayback: true)),
        ),
      ),
    );
  }
}

/// An emoji: a regular one as text, or one of [group]'s own (:name:) as its picture.
class EmojiGlyph extends StatelessWidget {
  const EmojiGlyph(this.code, {super.key, this.size = 22, this.group});
  final String code;
  final double size;
  final Group? group;

  @override
  Widget build(BuildContext context) {
    final custom = group?.emoji(code);
    if (custom != null) return CustomEmojiImage(custom, size: size * 1.15);
    return Text(code, style: TextStyle(fontSize: size));
  }
}

/// [text] with [group]'s own emojis (:name:) as their pictures, [size] high; [plain] makes the spans of the words
/// between them.
List<InlineSpan> withCustomEmojis(String text, Group? group, double size, {InlineSpan Function(String words)? plain}) {
  final words = plain ?? (String w) => TextSpan(text: w);
  if (group == null || group.emojis.isEmpty) return [words(text)];
  final spans = <InlineSpan>[];
  var at = 0;
  for (final match in customEmojiCode.allMatches(text)) {
    final emoji = group.emoji(match[0]!);
    if (emoji == null) continue;
    if (match.start > at) spans.add(words(text.substring(at, match.start)));
    spans.add(
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: CustomEmojiImage(emoji, size: size),
        ),
      ),
    );
    at = match.end;
  }
  if (at < text.length) spans.add(words(text.substring(at)));
  return spans;
}

/// [text] without [group]'s own emojis, and how many there were.
(String, int) withoutCustomEmojis(String text, Group? group) {
  if (group == null || group.emojis.isEmpty) return (text, 0);
  var count = 0;
  final rest = text.replaceAllMapped(customEmojiCode, (m) {
    if (group.emoji(m[0]!) == null) return m[0]!;
    count++;
    return ' ';
  });
  return (rest, count);
}

/// A server's picture: its icon, or its initials without one. [picture] shows a new icon before it's saved.
class ServerAvatar extends StatelessWidget {
  const ServerAvatar(this.id, this.name, {super.key, this.icon, this.size = 40, this.picture});
  final String id;
  final String name;

  /// The icon's version (null: none).
  final String? icon;
  final double size;
  final Uint8List? picture;

  @override
  Widget build(BuildContext context) {
    final initials = Avatar(name, size: size, group: true);
    Widget show(Uint8List bytes) => SizedBox.square(
      dimension: size,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: ClipOval(child: WhileActive(child: Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true))),
      ),
    );
    if (picture != null) return show(picture!);
    final version = icon;
    if (version == null) return initials;
    final api = AppScope.of(context).api;
    return FutureBuilder(
      future: _cached('server:$id:$version', () => api.groupIcon(id)),
      builder: (context, got) => got.data == null ? initials : show(got.data!),
    );
  }
}
