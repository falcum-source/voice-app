// A name in a role's colours: one colour, a gradient from the role's colour to its second, or a gradient that slowly
// slides along (animated).
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart' show AppScope;
import 'font_choices.dart' show nameStyleOf;
import 'window_active.dart';
import 'settled.dart';

Color _rgb(int rgb) => Color(0xFF000000 | rgb);

/// Ready-made gradients for roles: (name, colour, second colour).
const rolePresets = [
  ('Sunset', 0xFF5F6D, 0xFFC371),
  ('Ocean', 0x2193B0, 0x6DD5ED),
  ('Aurora', 0x00F5A0, 0x00D9F5),
  ('Candy', 0xFF61D2, 0xFE9090),
  ('Fire', 0xF12711, 0xF5AF19),
  ('Galaxy', 0x7F00FF, 0xE100FF),
  ('Toxic', 0xA8FF78, 0x78FFD6),
  ('Ice', 0xE0EAFC, 0x74EBD5),
  ('Royal', 0x8E2DE2, 0x4A00E0),
  ('Gold', 0xF7971E, 0xFFD200),
];

/// The gradient for [color] → [color2], slid along by [shift] (0 to 1 is one full loop).
LinearGradient roleGradient(int color, int color2, {double shift = 0}) =>
    LinearGradient(colors: [_rgb(color), _rgb(color2)], tileMode: TileMode.mirror, transform: _Slide(shift));

class _Slide extends GradientTransform {
  const _Slide(this.shift);
  final double shift;

  // The gradient mirrors every width, so sliding by two widths comes back to where it started.
  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) => Matrix4.translationValues(shift * 2 * bounds.width, 0, 0);
}

/// Every sliding name moves along this one clock: one loop every 4 seconds.
final _slideClock = SlowClock(const Duration(seconds: 4), effect: true);

/// [text] in a role's colours; plain (in [style]'s colour) with no role.
class RoleName extends StatelessWidget {
  const RoleName(this.text, {super.key, this.color, this.color2, this.animated = false, this.style, this.overflow});

  /// In the colours of [role] (the person's highest role), or plain without one.
  RoleName.of(this.text, Role? role, {super.key, this.style, this.overflow})
    : color = role?.color,
      color2 = role?.color2,
      animated = role?.animated ?? false;

  final String text;
  final int? color;
  final int? color2;
  final bool animated;
  final TextStyle? style;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final color = this.color;
    final color2 = this.color2;
    if (color == null || color2 == null) {
      return Text(
        text,
        overflow: overflow,
        style: color == null ? style : (style ?? const TextStyle()).copyWith(color: _rgb(color)),
      );
    }
    Widget paint(double shift) => ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => roleGradient(color, color2, shift: shift).createShader(bounds),
      child: Text(
        text,
        overflow: overflow,
        style: (style ?? const TextStyle()).copyWith(color: Colors.white),
      ),
    );
    if (!animated) return paint(0);
    // Its own layer, so only the name is drawn again as it slides, not everything around it.
    return RepaintBoundary(
      child: ListenableBuilder(listenable: whileShown(context, _slideClock), builder: (context, _) => paint(_slideClock.value)),
    );
  }
}

/// A role's colour as a dot: a gradient one for gradient roles.
class RoleDot extends StatelessWidget {
  const RoleDot({super.key, required this.color, this.color2, this.size = 20});
  RoleDot.of(Role role, {super.key, this.size = 20}) : color = role.color, color2 = role.color2;
  final int color;
  final int? color2;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color2 == null ? _rgb(color) : null,
      gradient: color2 == null
          ? null
          : LinearGradient(colors: [_rgb(color), _rgb(color2!)], begin: Alignment.topLeft, end: Alignment.bottomRight),
    ),
  );
}

/// Role pictures fetched so far, by role and version: each is fetched once however often it shows.
final _iconCache = <String, Future<Uint8List?>>{};

/// A role's icon: its emoji, or its picture.
class RoleIcon extends StatelessWidget {
  const RoleIcon(this.role, {super.key, this.size = 16, this.picture});
  final Role role;
  final double size;

  /// A picture chosen but not saved yet, shown instead (in the role's settings).
  final Uint8List? picture;

  @override
  Widget build(BuildContext context) {
    final emoji = role.icon;
    final version = role.iconPicture;
    Widget image(Uint8List bytes) => ClipRRect(
      borderRadius: BorderRadius.circular(size * .2),
      // A moving role picture moves only while the app is the window you're using (it's next to names in the
      // member list, on screen the whole time).
      child: WhileActive(
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheWidth: (size * 2 * MediaQuery.devicePixelRatioOf(context)).ceil(),
        ),
      ),
    );
    if (picture != null) return image(picture!);
    if (emoji != null) {
      return SizedBox(
        width: size,
        height: size,
        child: FittedBox(child: Text(emoji, style: TextStyle(fontSize: size, height: 1))),
      );
    }
    if (version == null) return const SizedBox.shrink();
    final api = AppScope.of(context).api;
    final key = '${role.id}:$version';
    // The newest 100 are kept (a role's older versions go first, as they're no longer asked for).
    final bytes = _iconCache.remove(key) ?? keepSettled(api.roleIcon(role.id).catchError((Object _) => null));
    _iconCache[key] = bytes;
    while (_iconCache.length > 100) {
      _iconCache.remove(_iconCache.keys.first);
    }
    return Tooltip(
      message: role.name,
      child: settledBuilder(
        bytes,
        builder: (context, got) => got.data == null ? SizedBox.square(dimension: size) : image(got.data!),
      ),
    );
  }
}

/// Someone's name in a server: in their highest role's colours, with the icon of their highest role that has one.
/// Outside a server ([group] null) it's plain, in [fallback]'s colour. Either way in the font they picked for it.
class MemberName extends StatelessWidget {
  const MemberName(
    this.name, {
    super.key,
    required this.group,
    required this.userId,
    this.style,
    this.overflow,
    this.fallback,
    this.suffix = '',
    this.fontOf,
  });
  final String name;

  /// Whose name font it's in when [name] isn't their username (as "You" for yourself).
  final String? fontOf;

  /// After the name, as " (you)".
  final String suffix;
  final Group? group;
  final String userId;
  final TextStyle? style;
  final TextOverflow? overflow;

  /// The colour without a role.
  final Color? fallback;

  @override
  Widget build(BuildContext context) {
    final role = group?.topRoleOf(userId);
    final iconRole = group?.iconRoleOf(userId);
    // In a server, the nickname they go by there (if they set one) instead of their display name.
    final shown = group?.nameOf(name) ?? shownName(name);
    final style = nameStyleOf(fontOf ?? name, this.style); // in the font they picked for their name, if they did
    final text = role == null
        ? Text(shown + suffix, overflow: overflow, style: fallback == null ? style : (style ?? const TextStyle()).copyWith(color: fallback))
        : RoleName.of(shown + suffix, role, style: style, overflow: overflow);
    // Their talking streak (3 days or more in a row): from the server's member list, else as last seen elsewhere.
    final member = group?.members.where((m) => m.id == userId).firstOrNull;
    final streak = member != null && member.streak > 0 ? member.streak : AppScope.of(context).streakOf(userId);
    if (iconRole == null && streak <= 0) return text;
    final size = (style?.fontSize ?? 14) * 1.2;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: text),
        if (iconRole != null) ...[
          const SizedBox(width: 4),
          Tooltip(message: iconRole.name, child: RoleIcon(iconRole, size: size)),
        ],
        if (streak > 0) ...[const SizedBox(width: 4), StreakFlame(streak, size: size)],
      ],
    );
  }
}

/// A talking streak by someone's name: a flame with how many days in a row they've talked.
class StreakFlame extends StatelessWidget {
  const StreakFlame(this.days, {super.key, this.size = 16});
  final int days;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: '$days-day talking streak',
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('🔥', style: TextStyle(fontSize: size * .8, height: 1)),
        Text(
          '$days',
          style: TextStyle(fontSize: size * .7, height: 1, fontWeight: FontWeight.w700, color: const Color(0xFFFF8A1F)),
        ),
      ],
    ),
  );
}
