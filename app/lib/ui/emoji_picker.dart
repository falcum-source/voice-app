// Every emoji you can react with, by category (your favourites and the server's own first), with a search, in a
// frosted-glass panel. Opened from the + in the reactions bar and "More emoji" beside the message box.
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../emoji_names.dart';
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
  const Glass({super.key, required this.child, this.radius = 16, this.padding});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: shape,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0x38FFFFFF), Color(0x14FFFFFF)],
              ),
              border: Border.all(color: const Color(0x33FFFFFF)),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Shows every emoji, and [group]'s own first; returns the one picked (:name: for a server's own), or null.
Future<String?> pickEmoji(BuildContext context, {Group? group}) => showGeneralDialog<String>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Close',
  barrierColor: Colors.black38,
  transitionDuration: const Duration(milliseconds: 200),
  transitionBuilder: (context, animation, _, child) => FadeTransition(
    opacity: animation,
    child: ScaleTransition(
      scale: Tween(begin: .94, end: 1.0).animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
      child: child,
    ),
  ),
  pageBuilder: (context, _, _) => _EmojiPicker(group),
);

/// Emojis whose names match [query] (":fire", "thumbs up", "joy"): [group]'s own first (as [CustomEmoji]), then
/// standard ones (as strings), names starting with it before names containing it. Each emoji once.
List<Object> searchEmojis(String query, Group? group, {int limit = 80}) {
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
  final standard = [
    for (final (name, emoji) in emojiNames)
      if (rank(name) < 4) (rank(name), emoji),
  ];
  // A stable sort: within a rank, the usual order (smileys first).
  final ordered = [for (var r = 0; r < 4; r++) ...standard.where((e) => e.$1 == r).map((e) => e.$2)];
  return [...own, ...ordered.toSet()].take(limit).toList();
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

/// [code] as it shows: a standard emoji as text, a server's own as its picture (null if [group] doesn't have it).
Widget? emojiFace(String code, Group? group, {double size = 26}) {
  if (code.length > 2 && code.startsWith(':') && code.endsWith(':')) {
    final own = group?.emoji(code);
    return own == null ? null : CustomEmojiImage(own, size: size + 4);
  }
  return Text(code, style: TextStyle(fontSize: size));
}

class _EmojiPicker extends StatefulWidget {
  const _EmojiPicker(this.group);
  final Group? group;
  @override
  State<_EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<_EmojiPicker> {
  static const _favorites = -2;
  static const _own = -1;

  /// Which category shows: [_favorites], [_own] (the server's emojis), or one of [_categories].
  int? category;
  final search = TextEditingController();

  List<CustomEmoji> get own => widget.group?.emojis ?? const [];

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final screen = MediaQuery.sizeOf(context);
    return Center(
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox(
          width: screen.width < 420 ? screen.width - 24 : 380,
          height: screen.height < 560 ? screen.height - 48 : 480,
          child: Glass(
            radius: 20,
            // Nearly solid: the chat behind mustn't show through the emojis.
            child: DecoratedBox(
              decoration: BoxDecoration(color: const Color(0xE6111216), borderRadius: BorderRadius.circular(20)),
              child: ListenableBuilder(
                listenable: Listenable.merge([state, search]),
                builder: (context, _) {
                  final favorites = [
                    for (final code in state.favoriteEmojis)
                      if (emojiFace(code, widget.group) != null) code,
                  ];
                  // Favourites first when you have some, else the server's own, else smileys.
                  final showing =
                      category ??
                      (favorites.isNotEmpty
                          ? _favorites
                          : own.isNotEmpty
                          ? _own
                          : 0);
                  final query = search.text.trim();
                  final (String name, List<Widget> cells) = query.isNotEmpty
                      ? (
                          'Results',
                          [
                            for (final found in searchEmojis(query, widget.group))
                              switch (found) {
                                CustomEmoji e => _cell(e.code, CustomEmojiImage(e, size: 30)),
                                _ => _cell(found as String, Text(found, style: const TextStyle(fontSize: 26))),
                              },
                          ],
                        )
                      : showing == _favorites
                      ? ('Favourites', [for (final code in favorites) _cell(code, emojiFace(code, widget.group)!)])
                      : showing == _own
                      ? (widget.group!.name, [for (final e in own) _cell(e.code, CustomEmojiImage(e, size: 30))])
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
                            Text(
                              _touch ? 'Hold one to favourite it' : 'Right-click one to favourite it',
                              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: cells.isEmpty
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
              ),
            ),
          ),
        ),
      ),
    );
  }

  static bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  Widget _cell(String code, Widget face) =>
      EmojiCell(code: code, onPick: () => Navigator.pop(context, code), child: face);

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
