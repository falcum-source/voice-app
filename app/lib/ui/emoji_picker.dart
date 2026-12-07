// Every emoji you can react with, by category (and the server's own first), in a frosted-glass panel. Opened from the + in the reactions bar.
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../api.dart';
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

class _EmojiPicker extends StatefulWidget {
  const _EmojiPicker(this.group);
  final Group? group;
  @override
  State<_EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<_EmojiPicker> {
  /// -1 is the server's own emojis.
  late var category = own.isEmpty ? 0 : -1;
  List<CustomEmoji> get own => widget.group?.emojis ?? const [];

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final (name, _, list) = category < 0 ? (widget.group!.name, null, '') : _categories[category];
    final emojis = list.split(' ').where((e) => e.isNotEmpty).toList();
    return Center(
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox(
          width: screen.width < 420 ? screen.width - 24 : 380,
          height: screen.height < 520 ? screen.height - 48 : 440,
          child: Glass(
            radius: 20,
            child: Column(
              children: [
                // The categories, as a row of icons.
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                  child: Row(
                    children: [
                      if (own.isNotEmpty)
                        Expanded(
                          child: IconButton(
                            tooltip: widget.group!.name,
                            isSelected: category < 0,
                            icon: const Icon(Icons.dns_outlined, size: 20, color: Colors.white60),
                            selectedIcon: Icon(Icons.dns_rounded, size: 20, color: accent),
                            onPressed: () => setState(() => category = -1),
                          ),
                        ),
                      for (final (i, (label, icon, _)) in _categories.indexed)
                        Expanded(
                          child: IconButton(
                            tooltip: label,
                            isSelected: i == category,
                            icon: Icon(icon, size: 20, color: Colors.white60),
                            selectedIcon: Icon(icon, size: 20, color: accent),
                            onPressed: () => setState(() => category = i),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      name,
                      style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                ),
                Expanded(
                  child: GridView.extent(
                    key: ValueKey(category),
                    maxCrossAxisExtent: 44,
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    children: [
                      if (category < 0)
                        for (final e in own)
                          InkResponse(
                            radius: 22,
                            onTap: () => Navigator.pop(context, e.code),
                            child: Center(child: CustomEmojiImage(e, size: 30)),
                          ),
                      for (final e in emojis)
                        InkResponse(
                          radius: 22,
                          onTap: () => Navigator.pop(context, e),
                          child: Center(child: Text(e, style: const TextStyle(fontSize: 26))),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
