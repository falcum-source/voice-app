// Every emoji you can react with, by category (your favourites and the server's own first, then your own and those of
// the servers you're in), with a search, in a frosted-glass panel. Opened from the + in the reactions bar and "More
// emoji" beside the message box.
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../emoji_names.dart';
import '../graphics_cache.dart' show LargeBlur;
import '../main.dart' show AppScope;
import 'custom_emoji.dart';
import 'theme.dart';

const _categories = <(String, IconData, String)>[
  (
    'Smileys',
    Icons.sentiment_satisfied_alt_outlined,
    '😀 😃 😄 😁 😆 😅 🤣 😂 🙂 🙃 😉 😊 😇 🥰 😍 🤩 😘 😗 😚 😙 🥲 😋 😛 😜 🤪 😝 🤑 🤗 🤭 🤫 🤔 🤐 🤨 😐 😑 😶 😏 '
        '😒 🙄 😬 🤥 😌 😔 😪 🤤 😴 😷 🤒 🤕 🤢 🤮 🤧 🥵 🥶 🥴 😵 🤯 🤠 🥳 😎 🤓 🧐 😕 😟 🙁 😮 😯 😲 😳 🥺 '
        '😦 😧 😨 😰 😥 😢 😭 😱 😖 😣 😞 😓 😩 😫 🥱 😤 😡 😠 🤬 😈 👿 💀 ☠️ 💩 🤡 👹 👺 👻 👽 👾 🤖 '
        '😺 😸 😹 😻 😼 😽 🙀 😿 😾 🙈 🙉 🙊',
  ),
  (
    'People',
    Icons.waving_hand_outlined,
    '👋 🤚 🖐️ ✋ 🖖 👌 🤌 🤏 ✌️ 🤞 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ 👍 👎 ✊ 👊 🤛 🤜 👏 🙌 👐 🤲 🤝 🙏 ✍️ '
        '💅 🤳 💪 🦾 🦵 🦶 👂 👃 🧠 👀 👁️ 👅 👄 💋 👶 🧒 👦 👧 🧑 👱 👨 🧔 👩 🧓 👴 👵 🙍 🙎 🙅 🙆 💁 '
        '🙋 🧏 🙇 🤦 🤷 👮 🕵️ 💂 🥷 👷 🤴 👸 👳 🤵 👰 🤰 🤱 👼 🎅 🤶 🦸 🦹 🧙 🧚 🧛 🧜 🧝 🧞 🧟 💆 💇 '
        '🚶 🧍 🧎 🏃 💃 🕺 👯 🧖 🧗 🤺 🏇 ⛷️ 🏂 🏌️ 🏄 🚣 🏊 ⛹️ 🏋️ 🚴 🚵 🤸 🤼 🤽 🤾 🤹 🧘 👭 👫 👬 💏 💑 👪',
  ),
  (
    'Animals',
    Icons.pets_outlined,
    '🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐽 🐸 🐵 🐔 🐧 🐦 🐤 🐣 🐥 🦆 🦅 🦉 🦇 🐺 🐗 🐴 🦄 🐝 🐛 '
        '🦋 🐌 🐞 🐜 🦟 🦗 🕷️ 🦂 🐢 🐍 🦎 🦖 🦕 🐙 🦑 🦐 🦞 🦀 🐡 🐠 🐟 🐬 🐳 🐋 🦈 🐊 🐅 🐆 🦓 🦍 🦧 🐘 '
        '🦛 🦏 🐪 🐫 🦒 🦘 🐃 🐂 🐄 🐎 🐖 🐏 🐑 🦙 🐐 🦌 🐕 🐩 🦮 🐈 🐓 🦃 🦚 🦜 🦢 🦩 🕊️ 🐇 🦝 🦨 🦡 🦦 '
        '🦥 🐁 🐀 🐿️ 🦔 🐾 🐉 🐲 🌵 🎄 🌲 🌳 🌴 🌱 🌿 ☘️ 🍀 🍁 🍂 🍃 🍄 🌾 💐 🌷 🌹 🥀 🌺 🌸 🌼 🌻 🌞 🌝 '
        '🌚 🌙 🌎 🪐 💫 ⭐ 🌟 ✨ ⚡ 🔥 💥 ☄️ ☀️ 🌤️ ⛅ 🌧️ ⛈️ 🌩️ ❄️ ☃️ ⛄ 🌬️ 💨 💧 💦 ☔ 🌊 🌈',
  ),
  (
    'Food',
    Icons.fastfood_outlined,
    '🍏 🍎 🍐 🍊 🍋 🍌 🍉 🍇 🍓 🫐 🍈 🍒 🍑 🥭 🍍 🥥 🥝 🍅 🍆 🥑 🥦 🥬 🥒 🌶️ 🌽 🥕 🧄 🧅 🥔 🍠 🥐 🥯 '
        '🍞 🥖 🥨 🧀 🥚 🍳 🧈 🥞 🧇 🥓 🥩 🍗 🍖 🌭 🍔 🍟 🍕 🥪 🥙 🧆 🌮 🌯 🥗 🥘 🥫 🍝 🍜 🍲 🍛 🍣 🍱 🥟 '
        '🍤 🍙 🍚 🍘 🍥 🥠 🍢 🍡 🍧 🍨 🍦 🥧 🧁 🍰 🎂 🍮 🍭 🍬 🍫 🍿 🍩 🍪 🌰 🥜 🍯 🥛 ☕ 🍵 🧃 🥤 🧋 🍶 '
        '🍺 🍻 🥂 🍷 🥃 🍸 🍹 🧉 🍾 🧊 🥄 🍴 🍽️',
  ),
  (
    'Activities',
    Icons.sports_esports_outlined,
    '🎮 🕹️ 🎲 ♟️ 🧩 🎯 🎳 🎰 ⚽ 🏀 🏈 ⚾ 🥎 🎾 🏐 🏉 🥏 🎱 🏓 🏸 🏒 🏑 🥍 🏏 🥅 ⛳ 🏹 🎣 🥊 🥋 🎽 '
        '🛹 🛼 ⛸️ 🥌 🎿 🏆 🥇 🥈 🥉 🏅 🎖️ 🎗️ 🎫 🎟️ 🎪 🎭 🎨 🎬 🎤 🎧 🎼 🎹 🥁 🎷 🎺 🎸 🪕 🎻 🎉 🎊 🎈 🎁 '
        '🎀 🪅 🎃 🎆 🎇 🧨',
  ),
  (
    'Travel',
    Icons.directions_car_outlined,
    '🚗 🚕 🚙 🚌 🚎 🏎️ 🚓 🚑 🚒 🚐 🛻 🚚 🚛 🚜 🛵 🏍️ 🚲 🛴 🚨 🚔 🚍 🚘 🚖 ✈️ 🛫 🛬 🚀 🛸 🚁 ⛵ 🚤 🛥️ '
        '🚢 ⚓ 🚧 ⛽ 🚦 🗺️ 🗿 🗽 🗼 🏰 🏯 🏟️ 🎡 🎢 🎠 ⛲ 🏖️ 🏝️ 🏜️ 🌋 ⛰️ 🏔️ 🗻 🏕️ 🏠 🏡 🏘️ 🏢 🏬 🏥 🏦 🏨 '
        '🏫 ⛪ 🕌 🌃 🌆 🌇 🌉 🌌 🌠 🎑',
  ),
  (
    'Objects',
    Icons.lightbulb_outline,
    '⌚ 📱 💻 ⌨️ 🖥️ 🖨️ 🖱️ 💾 💿 📀 📷 📸 📹 🎥 📞 ☎️ 📺 📻 🎙️ ⏰ ⌛ ⏳ 📡 🔋 🔌 💡 🔦 🕯️ 💸 💵 💰 💳 '
        '💎 ⚖️ 🔧 🔨 🛠️ ⛏️ 🔩 ⚙️ 🧱 ⛓️ 🧲 🔫 💣 🔪 🗡️ ⚔️ 🛡️ 🔮 💈 🧪 🌡️ 🧹 🧺 🧻 🚽 🛁 🔑 🗝️ 🚪 🛋️ 🛏️ 🧸 '
        '🖼️ 🛍️ 🛒 ✉️ 📦 📫 📜 📄 📅 📆 📋 📁 📰 📓 📚 📖 🔖 🔗 📎 📐 📏 📌 📍 ✂️ 🖊️ ✏️ 🔍 🔎 🔒 🔓',
  ),
  (
    'Symbols',
    Icons.favorite_border,
    '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❣️ 💕 💞 💓 💗 💖 💘 💝 💟 ☮️ ✝️ ☪️ ☯️ ☸️ ♈ ♉ ♊ ♋ ♌ ♍ ♎ ♏ '
        '♐ ♑ ♒ ♓ 🆔 ⚛️ 🉑 📴 📳 🈶 🆚 💮 🉐 ㊙️ ㊗️ 🅰️ 🅱️ 🆎 🆑 🅾️ 🆘 ❌ ⭕ 🛑 ⛔ 📛 🚫 💯 💢 ♨️ 🚷 🚯 🚳 '
        '🔞 📵 🚭 ❗ ❕ ❓ ❔ ‼️ ⁉️ 🔅 🔆 ⚠️ 🚸 🔱 ⚜️ 🔰 ♻️ ✅ 💹 ❇️ ✳️ ❎ 🌐 💠 Ⓜ️ 🌀 💤 🏧 🚾 ♿ 🅿️ 🚹 🚺 '
        '🚼 🚻 🚮 🎦 📶 🆗 🆙 🆒 🆕 🆓 0️⃣ 1️⃣ 2️⃣ 3️⃣ 4️⃣ 5️⃣ 6️⃣ 7️⃣ 8️⃣ 9️⃣ 🔟 #️⃣ *️⃣ ▶️ ⏸️ ⏹️ ⏺️ ⏭️ ⏮️ ⏩ ⏪ 🔀 '
        '🔁 🔂 ➕ ➖ ➗ ✖️ ♾️ 💲 ™️ ©️ ®️ 〰️ ➰ ➿ 🔚 🔙 🔛 🔝 🔜 ✔️ ☑️ 🔘 🔴 🟠 🟡 🟢 🔵 🟣 ⚫ ⚪ 🟥 🟧 🟨 '
        '🟩 🟦 🟪 ⬛ ⬜ 🔶 🔷 🔸 🔹 🔺 🔻 💬 💭 🗯️ ♠️ ♣️ ♥️ ♦️ 🃏 🎴 🀄 🔔 🔕 📣 📢 🎵 🎶 🏁 🚩 🏳️ 🏴 🏳️‍🌈',
  ),
  (
    'Flags',
    Icons.flag_outlined,
    '🇳🇱 🇧🇪 🇩🇪 🇫🇷 🇬🇧 🇮🇪 🇪🇸 🇵🇹 🇮🇹 🇨🇭 🇦🇹 🇩🇰 🇳🇴 🇸🇪 🇫🇮 🇵🇱 🇨🇿 🇬🇷 🇹🇷 🇺🇦 🇷🇴 🇭🇺 🇺🇸 🇨🇦 🇲🇽 🇧🇷 '
        '🇦🇷 🇨🇴 🇨🇱 🇯🇵 🇰🇷 🇨🇳 🇮🇳 🇮🇩 🇵🇭 🇹🇭 🇻🇳 🇦🇺 🇳🇿 🇿🇦 🇳🇬 🇪🇬 🇲🇦 🇸🇦 🇦🇪 🇮🇱 🇸🇷 🇪🇺 🇺🇳',
  ),
];

/// A frosted-glass panel: whatever is behind shows through, blurred, under a light tint and a thin bright edge.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = 16, this.padding, this.blur = true, this.over = false});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final bool blur;

  /// What's behind is blurred already: the same see-through panel, without a blur of its own.
  final bool over;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    final panel = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: blur
              ? const [Color(0x38FFFFFF), Color(0x14FFFFFF)]
              : const [Color(0xFF454548), Color(0xFF303033)],
        ),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: child,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: blur || defaultTargetPlatform != TargetPlatform.android
            ? const [BoxShadow(color: Color(0x66000000), blurRadius: 24, offset: Offset(0, 8))]
            : const [BoxShadow(color: Color(0x66000000), blurRadius: 8, offset: Offset(0, 3))],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: blur && !over
            ? LargeBlur(child: BackdropFilter(filter: popupBlur(context, mobileSigma: 22), child: panel))
            : panel,
      ),
    );
  }
}

/// Shows every emoji, and [group]'s own first; returns the one picked (:name: for [group]'s own), or null. With
/// [custom], your own emojis and those of the servers you're in too (as <:name:id>).
Future<String?> pickEmoji(BuildContext context, {Group? group, bool custom = false}) {
  if (custom) unawaited(AppScope.of(context).loadMyEmojis().catchError((Object _) {}));
  return _showPicker(context, group, custom);
}

Future<String?> _showPicker(BuildContext context, Group? group, bool custom) => showGeneralDialog<String>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Close',
  barrierColor: Colors.black38,
  transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 190),
  // Phones never give back the memory for emojis kept at the sizes in between (up to 128 MB).
  transitionBuilder: (context, animation, _, child) => surfaceMotion(
    animation,
    child,
    filterQuality: !kIsWeb && _EmojiPickerState._touch ? FilterQuality.medium : null,
  ),
  pageBuilder: (context, _, _) => _EmojiPicker(group, custom: custom),
);

/// The emoji grid on its own, to sit where the keyboard was (on a phone): each emoji tapped goes to [onPick] and it
/// stays open, as a keyboard would.
class EmojiPanel extends StatefulWidget {
  const EmojiPanel({super.key, required this.onPick, this.group});
  final ValueChanged<String> onPick;
  final Group? group;

  @override
  State<EmojiPanel> createState() => _EmojiPanelState();
}

class _EmojiPanelState extends State<EmojiPanel> {
  bool _loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading) return;
    _loading = true;
    unawaited(AppScope.of(context).loadMyEmojis().catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) => _EmojiPicker(widget.group, custom: true, onPick: widget.onPick);
}

/// Emojis whose names match [query] (":fire", "thumbs up", "joy"): [group]'s own first (as [CustomEmoji]), then those
/// of [anywhere] (yours and your servers', as <:name:id> strings), then standard ones (as strings), names starting
/// with it before names containing it. Each emoji once.
List<Object> searchEmojis(String query, Group? group, {int limit = 80, MyEmojis? anywhere}) {
  final typed = query.trim().toLowerCase().replaceAll(':', '').replaceAll(RegExp(r'[\s-]+'), '_');
  if (typed.isEmpty) return const [];
  // The exact name first (fire: 🔥 before firefighter), then names starting with it, then words in names, then anywhere.
  int rank(String name) => name == typed
      ? 0
      : name.startsWith(typed)
      ? 1
      : name.contains('_$typed')
      ? 2
      : name.contains(typed)
      ? 3
      : 4;
  final own = [
    for (final e in group?.emojis ?? const <CustomEmoji>[])
      if (rank(e.name.toLowerCase()) < 4) e,
  ]..sort((a, b) => rank(a.name.toLowerCase()).compareTo(rank(b.name.toLowerCase())));
  final ownIds = {for (final e in group?.emojis ?? const <CustomEmoji>[]) e.id};
  final seen = <String>{};
  final custom = [
    for (final e in anywhere?.all ?? const <CustomEmoji>[])
      if (!ownIds.contains(e.id) && rank(e.name.toLowerCase()) < 4 && seen.add(e.id)) e,
  ]..sort((a, b) => rank(a.name.toLowerCase()).compareTo(rank(b.name.toLowerCase())));
  final standard = [
    for (final (name, emoji) in emojiNames)
      if (rank(name) < 4) (rank(name), emoji),
  ];
  // A stable sort: within a rank, the usual order (smileys first).
  final ordered = [for (var r = 0; r < 4; r++) ...standard.where((e) => e.$1 == r).map((e) => e.$2)];
  return [...own, ...custom.map((e) => e.token), ...ordered.toSet()].take(limit).toList();
}

/// Adds [code] (an emoji, or a server's own as :name:) to your favourites, or takes it off, and says which.
void toggleFavoriteEmoji(BuildContext context, String code) {
  try {
    final added = AppScope.of(context).toggleFavoriteEmoji(code);
    showMessage(context, added ? 'Added to your favourite emojis' : 'Taken off your favourite emojis');
  } catch (e) {
    showError(context, e);
  }
}

/// One emoji to pick: tap picks it; hold it (touch) or right-click it (mouse) to favourite it, or take it off.
class EmojiCell extends StatelessWidget {
  const EmojiCell({super.key, required this.code, required this.child, required this.onPick, this.size = 40});

  /// The emoji, or a server's own as :name:.
  final String code;
  final Widget child;
  final VoidCallback onPick;
  final double size;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPress: () => toggleFavoriteEmoji(context, code),
    onSecondaryTap: () => toggleFavoriteEmoji(context, code),
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onPick,
      child: SizedBox(
        width: size,
        height: size,
        child: Center(child: child),
      ),
    ),
  );
}

/// [code] as it shows: a standard emoji as text, a custom one (<:name:id>, or :name: one of [group]'s own) as its
/// picture (null for a :name: [group] doesn't have).
Widget? emojiFace(String code, Group? group, {double size = 26}) {
  final anywhere = CustomEmoji.fromToken(code);
  if (anywhere != null) return CustomEmojiImage(anywhere, size: size + 4);
  if (code.length > 2 && code.startsWith(':') && code.endsWith(':')) {
    final own = group?.emoji(code);
    return own == null ? null : CustomEmojiImage(own, size: size + 4);
  }
  return Text(code, style: TextStyle(fontSize: size));
}

class _EmojiPicker extends StatefulWidget {
  const _EmojiPicker(this.group, {this.custom = false, this.onPick});
  final Group? group;
  final bool custom;

  /// Set in the keyboard-place panel: each emoji tapped goes here and the picker stays open.
  final ValueChanged<String>? onPick;
  @override
  State<_EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<_EmojiPicker> {
  static const _favorites = -3;
  static const _own = -2;
  static const _anywhere = -1;

  /// Which category shows: [_favorites], [_own] (the server's emojis), [_anywhere] (yours and your servers'), or one
  /// of [_categories].
  int? category;
  late final TextEditingController search = TextEditingController()
    ..addListener(() => _query.value = search.text.trim());

  /// What's searched for. (Not [search] itself: that also tells of the caret being put in the field, and every emoji
  /// was made again for it right after opening.)
  final _query = ValueNotifier('');

  List<CustomEmoji> get own => widget.group?.emojis ?? const [];

  @override
  void dispose() {
    search.dispose();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final content = ListenableBuilder(
      listenable: Listenable.merge([state, _query]),
      builder: (context, _) {
        final favorites = [
          for (final code in state.favoriteEmojis)
            if (emojiFace(code, widget.group) != null &&
                (widget.custom || CustomEmoji.fromToken(code) == null))
              code,
        ];
        // Yours, then each server's (the open one has its own tab).
        final anywhere = widget.custom ? state.myEmojis : null;
        final sections = <(String, List<CustomEmoji>)>[
          if (anywhere != null && anywhere.mine.isNotEmpty) ('Your emojis', anywhere.mine),
          for (final server in anywhere?.servers ?? const <ServerEmojis>[])
            if (server.id != widget.group?.id && server.emojis.isNotEmpty) (server.name, server.emojis),
        ];
        // Favourites first when you have some, else the server's own, else smileys.
        final showing =
            category ??
            (favorites.isNotEmpty
                ? _favorites
                : own.isNotEmpty
                ? _own
                : sections.isNotEmpty
                ? _anywhere
                : 0);
        final query = _query.value;
        final (String name, List<Widget> cells) = query.isNotEmpty
            ? (
                'Results',
                [
                  for (final found in searchEmojis(query, widget.group, anywhere: anywhere))
                    switch (found) {
                      CustomEmoji e => _cell(e.code, CustomEmojiImage(e, size: 30)),
                      _ => _cell(found as String, emojiFace(found, widget.group)!),
                    },
                ],
              )
            : showing == _favorites
            ? ('Favourites', [for (final code in favorites) _cell(code, emojiFace(code, widget.group)!)])
            : showing == _own
            ? (widget.group!.name, [for (final e in own) _cell(e.code, CustomEmojiImage(e, size: 30))])
            : showing == _anywhere
            ? ('Custom emojis', const <Widget>[])
            : (
                _categories[showing].$1,
                [
                  for (final e in _categories[showing].$3.split(' '))
                    if (e.isNotEmpty) _cell(e, Text(e, style: const TextStyle(fontSize: 26))),
                ],
              );
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: TextField(
                controller: search,
                autofocus: !_touch,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  isDense: true,
                  floatingLabelBehavior: FloatingLabelBehavior.never,
                  hintText: 'Search emoji',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: search.clear,
                        ),
                  filled: true,
                  fillColor: const Color(0x33000000),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            // The categories, as a row of icons.
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
              child: Row(
                children: [
                  _tab(
                    'Favourites',
                    Icons.star_border_rounded,
                    Icons.star_rounded,
                    query.isEmpty && showing == _favorites,
                    _favorites,
                  ),
                  if (own.isNotEmpty)
                    _tab(
                      widget.group!.name,
                      Icons.dns_outlined,
                      Icons.dns_rounded,
                      query.isEmpty && showing == _own,
                      _own,
                    ),
                  if (widget.custom)
                    _tab(
                      'Your emojis and your servers’',
                      Icons.face_outlined,
                      Icons.face,
                      query.isEmpty && showing == _anywhere,
                      _anywhere,
                    ),
                  for (final (i, (label, icon, _)) in _categories.indexed)
                    _tab(label, icon, icon, query.isEmpty && showing == i, i),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Flexible(
                    flex: 3,
                    child: Text(
                      _touch ? 'Hold one to favourite it' : 'Right-click one to favourite it',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: query.isEmpty && showing == _anywhere
                  ? _anywhereList(sections)
                  : cells.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          query.isNotEmpty
                              ? 'No emoji called “$query”.'
                              : _touch
                              ? 'No favourites yet. Hold any emoji to add it here.'
                              : 'No favourites yet. Right-click any emoji to add it here.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    )
                  : GridView.extent(
                      key: ValueKey(query.isNotEmpty ? 'search' : showing),
                      maxCrossAxisExtent: 44,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      children: cells,
                    ),
            ),
          ],
        );
      },
    );
    // In the panel that takes the keyboard's place: no box of its own.
    if (widget.onPick != null) return Material(type: MaterialType.transparency, child: content);
    final screen = MediaQuery.sizeOf(context);
    return Center(
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox(
          width: screen.width < 420 ? screen.width - 24 : 380,
          height: screen.height < 560 ? screen.height - 48 : 480,
          child: Glass(
            radius: 20,
            // Phones do without the blur, which had to be drawn at every frame while the emojis scroll.
            blur: !_touch,
            // Nearly solid: the chat behind mustn't show through the emojis.
            child: DecoratedBox(
              decoration: BoxDecoration(color: const Color(0xE6111216), borderRadius: BorderRadius.circular(20)),
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  static bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  /// Your emojis and each server's, under their names; or how to get some.
  Widget _anywhereList(List<(String, List<CustomEmoji>)> sections) {
    if (sections.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _touch
                ? 'No custom emojis yet. Add your own in Settings, or hold one in a message to save it.'
                : 'No custom emojis yet. Add your own in Settings, or right-click one in a message to save it.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      children: [
        for (final (i, (title, emojis)) in sections.indexed) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(8, i == 0 ? 2 : 10, 8, 4),
            child: Text(
              title,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 12.5),
            ),
          ),
          Wrap(
            children: [
              for (final e in emojis)
                SizedBox.square(dimension: 44, child: _cell(e.token, CustomEmojiImage(e, size: 30))),
            ],
          ),
        ],
      ],
    );
  }

  Widget _cell(String code, Widget face) =>
      EmojiCell(
    code: code,
    onPick: () => widget.onPick != null ? widget.onPick!(code) : Navigator.pop(context, code),
    child: face,
  );

  Widget _tab(String label, IconData icon, IconData selectedIcon, bool selected, int value) => Expanded(
    child: IconButton(
      tooltip: label,
      isSelected: selected,
      icon: Icon(icon, size: 20, color: Colors.white60),
      selectedIcon: Icon(selectedIcon, size: 20, color: accent),
      onPressed: () {
        search.clear();
        setState(() => category = value);
      },
    ),
  );
}
