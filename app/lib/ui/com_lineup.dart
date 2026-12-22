import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../com.dart';
import '../l10n/language.dart';
import '../state.dart';
import 'card_styles.dart';
import 'com_emblem.dart';
import 'font_choices.dart';
import 'profile_banner.dart';
import 'com_view.dart' show openComProfile;
import 'role_name.dart';
import 'theme.dart';

/// Leader in the middle, followed by the two inner seats and then the outer seats.
class ComLineup extends StatelessWidget {
  const ComLineup(
    this.state,
    this.group,
    this.members,
    this.current,
    this.selected,
    this.invite, {
    required this.manage,
    super.key,
  });
  final AppState state;
  final Group group;
  final List<PartyMember> members;
  final ComState current;
  final ComRank selected;
  final VoidCallback? invite;
  final void Function(String action, String other)? manage;

  Future<void> _menu(BuildContext context, User person, Offset point) async {
    final s = context.l10n;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final local = overlay.globalToLocal(point);
    final action = await showMenu<String>(
      semanticLabel: s.comPartyManage,
      context: context,
      position: RelativeRect.fromRect(local & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        PopupMenuItem(
          value: 'transfer',
          child: Row(
            children: [
              Icon(Icons.star_rounded, color: accent, size: 19),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.comPartyTransfer),
                    if (current.pending.isNotEmpty)
                      Text(s.comTransferNote, style: const TextStyle(fontSize: 11, color: mutedText)),
                  ],
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'kick',
          child: Row(
            children: [
              const Icon(Icons.person_remove_outlined, color: danger, size: 19),
              const SizedBox(width: 10),
              Expanded(
                child: Text(s.comPartyKick, style: const TextStyle(color: danger)),
              ),
            ],
          ),
        ),
      ],
    );
    if (context.mounted && action != null) manage?.call(action, person.id);
  }

  ComRank? _rank(String id) =>
      id == state.user?.id ? selected : current.partyRanks[id]?.where((r) => r.size == selected.size).firstOrNull;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) {
      final desktop = MediaQuery.sizeOf(context).width >= 820 && space.maxWidth >= 490;
      final gap = desktop ? (space.maxWidth * .014).clamp(9.0, 22.0) : 3.0;
      final width = (space.maxWidth - 6 * gap) / 5;
      final diameter = (space.maxWidth / 6.7).clamp(34.0, 76.0);
      final axis = diameter + 12;
      final lift = desktop ? (width * .14).clamp(12.0, 44.0) : 0.0;
      final height = math.max(
        width * 1.78,
        ProfileBanner.heightFor(width) + 62 + MediaQuery.textScalerOf(context).scale(width >= 210 ? 190 : 136),
      );
      return Padding(
        padding: EdgeInsets.fromLTRB(gap, desktop ? 9 : 6, gap, desktop ? 20 : 16),
        child: CustomPaint(
          painter: desktop ? null : _PartyRings(accent, axis / 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final i in [3, 1, 0, 2, 4]) ...[
                if (i != 3) SizedBox(width: gap),
                Expanded(
                  flex: !desktop && i == 0 ? 14 : 10,
                  child: Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : lift),
                    child: _seat(context, i, desktop, width, desktop ? height : axis, diameter),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _seat(BuildContext context, int i, bool desktop, double width, double extent, double diameter) {
    if (i >= members.length + current.pending.length) {
      if (desktop) {
        final size = (width * .18).clamp(28.0, 46.0);
        return Tooltip(
          message: context.l10n.comInviteParty,
          child: _Slot(
            empty: true,
            leader: false,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: invite,
                hoverColor: accent.withValues(alpha: .09),
                child: SizedBox(
                  height: extent,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Transform.rotate(
                        angle: math.pi / 4,
                        child: Container(
                          width: size,
                          height: size,
                          decoration: BoxDecoration(
                            border: Border.all(color: invite == null ? Colors.white12 : Colors.white38),
                          ),
                          child: Transform.rotate(
                            angle: -math.pi / 4,
                            child: Icon(
                              Icons.add_rounded,
                              size: size * .74,
                              color: invite == null ? Colors.white24 : Colors.white70,
                            ),
                          ),
                        ),
                      ),
                      if (invite != null) ...[
                        SizedBox(height: size * .8),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              context.l10n.comInviteParty.toUpperCase(),
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: (width * .07).clamp(13.0, 18.0),
                                letterSpacing: 1.2,
                                color: mutedText,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
      const border = CircleBorder(side: BorderSide(color: Colors.white24));
      final button = Material(
        color: panelColor,
        shape: border,
        child: InkWell(
          customBorder: border,
          onTap: invite,
          child: SizedBox(
            height: diameter,
            width: diameter,
            child: Icon(Icons.add_rounded, size: diameter * .54, color: invite == null ? Colors.white24 : mutedText),
          ),
        ),
      );
      return SizedBox(
        height: extent,
        child: Center(
          child: invite == null ? button : Tooltip(message: context.l10n.comInviteParty, child: button),
        ),
      );
    }
    final pending = i >= members.length;
    final member = pending ? current.pending[i - members.length] : members[i];
    final user = group.memberById(member.id) ?? User(member.id, member.username);
    final rank = _rank(user.id);
    final leader = i == 0;
    final size = leader ? extent : diameter;
    void open() => openComProfile(context, user, mode: selected.size);
    final controls = !leader && !pending && manage != null;
    Widget interactive(Widget child) => !controls
        ? child
        : GestureDetector(
            onSecondaryTapDown: (e) => _menu(context, user, e.globalPosition),
            onLongPressStart: (e) => _menu(context, user, e.globalPosition),
            child: child,
          );
    final cancel = pending && manage != null
        ? IconButton(
            tooltip: context.l10n.comRevoke,
            icon: const Icon(Icons.close_rounded, size: 17),
            style: IconButton.styleFrom(backgroundColor: panelColor, foregroundColor: accent),
            onPressed: () => manage!('revoke', user.id),
          )
        : null;
    if (desktop) {
      // Keep the ink and pointer region inside the same angled clip as the
      // banner. Ink on the page Material would bleed into the cutouts.
      return SizedBox(
        height: extent,
        child: _Slot(
          empty: false,
          leader: leader,
          child: interactive(
            Stack(
              fit: StackFit.expand,
              children: [
                Opacity(
                  opacity: pending ? .44 : 1,
                  child: _PlayerCard(
                    state,
                    group,
                    user,
                    rank,
                    leader,
                    current.appearanceVersions[user.id],
                    key: ValueKey(user.id),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: Tooltip(
                    message: user.username,
                    triggerMode: controls ? TooltipTriggerMode.manual : TooltipTriggerMode.longPress,
                    child: InkWell(
                      onTap: open,
                      hoverColor: accent.withValues(alpha: .08),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                if (pending)
                  Positioned(
                    left: 5,
                    right: 5,
                    bottom: extent * .145,
                    child: IgnorePointer(
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: panelColor, borderRadius: BorderRadius.circular(14)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                context.l10n.comPending,
                                style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (cancel != null) Positioned(right: 6, top: 10, child: cancel),
              ],
            ),
          ),
        ),
      );
    }
    final card = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // All five slots reserve the same circle row. Text never moves a circle.
        SizedBox(
          height: extent,
          child: Center(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: panelColor,
                    border: Border.all(color: leader ? accent : Colors.white24, width: 2),
                  ),
                  padding: const EdgeInsets.all(3),
                  child: Opacity(
                    opacity: pending ? .44 : 1,
                    child: Avatar(user.username, size: size - 10),
                  ),
                ),
                if (leader) const Positioned(bottom: 0, right: 0, child: _Leader()),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          user.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
        if (pending) ...[
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(context.l10n.comPending, style: const TextStyle(fontSize: 11, color: mutedText)),
          ),
          ?cancel,
        ],
        if (rank != null) ...[
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                ComEmblem.of(rank, size: 16),
                const SizedBox(width: 4),
                Text(
                  context.l10n.comEloValue('${rank.rating}'),
                  style: TextStyle(fontSize: 11, color: leader ? accent : mutedText, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    return interactive(
      Tooltip(
        message: user.username,
        triggerMode: controls ? TooltipTriggerMode.manual : TooltipTriggerMode.longPress,
        child: InkWell(borderRadius: BorderRadius.circular(14), onTap: open, child: card),
      ),
    );
  }
}

// Shared outline gives styled profiles and empty seats the same footprint.
class _Slot extends StatelessWidget {
  const _Slot({required this.child, required this.empty, required this.leader});
  final Widget child;
  final bool empty, leader;
  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _SlotBorder(leader, leader ? accent : Colors.white24),
    child: ClipPath(
      clipper: const _SlotPath(),
      child: CustomPaint(painter: empty ? _Stripes(surfaceColor, panelColor) : null, child: child),
    ),
  );
}

class _SlotPath extends CustomClipper<Path> {
  const _SlotPath();
  @override
  Path getClip(Size size) {
    final w = size.width, h = size.height;
    final cut = math.min(w * .09, 22.0);
    return Path()
      ..moveTo(0, 0)
      ..lineTo(w - cut, 0)
      ..lineTo(w, cut)
      ..lineTo(w, h - cut * 1.6)
      ..lineTo(w / 2, h)
      ..lineTo(0, h - cut * 1.6)
      ..close();
  }

  @override
  bool shouldReclip(_SlotPath oldClipper) => false;
}

class _SlotBorder extends CustomPainter {
  const _SlotBorder(this.leader, this.color);
  final bool leader;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = const _SlotPath().getClip(size);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = leader ? 2 : 1
      ..color = color;
    if (leader) {
      final glow = Rect.fromCenter(center: Offset(size.width / 2, size.height - 3), width: size.width, height: 38);
      canvas.drawOval(
        glow,
        Paint()
          ..shader = RadialGradient(colors: [color.withValues(alpha: .33), color.withValues(alpha: 0)])
              .createShader(glow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SlotBorder oldDelegate) => oldDelegate.leader != leader || oldDelegate.color != color;
}

class _Stripes extends CustomPainter {
  const _Stripes(this.top, this.bottom);
  final Color top, bottom;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ).createShader(rect),
    );
    final pen = Paint()
      ..color = lineColor.withValues(alpha: .043)
      ..strokeWidth = .85;
    for (double x = -size.height; x < size.width; x += 16) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), pen);
    }
  }

  @override
  bool shouldRepaint(_Stripes oldDelegate) => oldDelegate.top != top || oldDelegate.bottom != bottom;
}

class _Leader extends StatelessWidget {
  const _Leader();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
    child: Icon(Icons.star_rounded, color: accentInk, size: 13, semanticLabel: context.l10n.comLeader),
  );
}

/// Reuse the profile's actual banner, frame, font and role colours. Loading the
/// profile once per seat keeps four-second queue updates out of the profile API.
class _PlayerCard extends StatefulWidget {
  const _PlayerCard(this.state, this.group, this.user, this.rank, this.leader, this.version, {super.key});
  final String? version;
  final AppState state;
  final Group group;
  final User user;
  final ComRank? rank;
  final bool leader;

  @override
  State<_PlayerCard> createState() => _PlayerCardState();
}

class _PlayerCardState extends State<_PlayerCard> {
  late final cards = widget.state.profileCards;
  late Future<Profile> profile = cards.load(widget.user.id, widget.group.id);

  @override
  void didUpdateWidget(_PlayerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.version != oldWidget.version) {
      profile = cards.load(widget.user.id, widget.group.id, force: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Profile>(
    future: profile,
    initialData: cards.peek(widget.user.id, widget.group.id),
    builder: (context, snapshot) {
      final person = widget.user;
      final me = widget.state.user?.id == person.id;
      final look = (me ? cards.myComLook : null) ?? snapshot.data?.look.inCom(snapshot.data?.comCard);
      final style = cardStyleOf(look?.cardStyle);
      final banner = ProfileBanner.colorOf(person.username, look);
      final top = style.top(banner);
      final role = widget.group.rolesOf(person).where((r) => !r.plain).firstOrNull;
      final rank = widget.rank;
      return StyledCard(
        style: style,
        banner: banner,
        radius: 0,
        blur: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final pad = w < 125 ? 7.0 : 11.0;
            final large = w >= 210;
            final size = (w * .34).clamp(32.0, 82.0);
            final header = math.max(
              size / 2 + 6,
              math.min(
                constraints.maxHeight * .46,
                constraints.maxHeight - size / 2 - MediaQuery.textScalerOf(context).scale(large ? 227 : 172),
              ),
            );
            final tone = CardTone.muted(context);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: header + size / 2 + 5,
                  child: Stack(
                    children: [
                      CardEffectOver(
                        keepScene: look?.keepBannerEffect ?? false,
                        child: ProfileBanner(userId: person.id, username: person.username, look: look, height: header),
                      ),
                      Positioned(
                        left: (w - size - 6) / 2,
                        top: header - size / 2 - 3,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(shape: BoxShape.circle, color: top),
                          child: Avatar(
                            person.username,
                            size: size,
                            status: widget.state.statusOf(person) ?? snapshot.data?.user.status,
                            statusRing: top,
                          ),
                        ),
                      ),
                      if (widget.leader) Positioned(right: pad, top: header + 5, child: const _Leader()),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(pad, large ? 12 : 5, pad, math.min(37.0, w * .16 + 6)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        RoleName.of(
                          widget.group.nicknameOf(person.username) ?? person.name,
                          role,
                          overflow: TextOverflow.ellipsis,
                          style: nameStyleOf(
                            person.username,
                            TextStyle(fontWeight: FontWeight.w800, fontSize: large ? 24 : 16),
                          ),
                        ),
                        Text(
                          person.username,
                          style: TextStyle(color: tone, fontSize: large ? 14 : 11),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const Spacer(),
                        if (rank != null)
                          Container(
                            width: double.infinity,
                            padding: EdgeInsets.symmetric(vertical: large ? 10 : 7, horizontal: 7),
                            decoration: BoxDecoration(color: style.box(banner), borderRadius: BorderRadius.circular(9)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    children: [
                                      ComEmblem.of(rank, size: large ? 26 : 16),
                                      SizedBox(width: large ? 7 : 4),
                                      Text(
                                        rank.placed ? rank.title : context.l10n.comUnranked,
                                        style: TextStyle(
                                          color: tone,
                                          fontSize: large ? 14 : 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    context.l10n.comEloValue('${rank.rating}'),
                                    style: TextStyle(
                                      color: CardTone.accentOf(context),
                                      fontSize: large ? 24 : 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    context.l10n.comRecord('${rank.losses}', '${rank.wins}'),
                                    style: TextStyle(color: tone, fontSize: large ? 14 : 11),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
    },
  );
}

class _PartyRings extends CustomPainter {
  const _PartyRings(this.tone, this.y);
  final Color tone;
  final double y;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, y);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = tone.withValues(alpha: .08);
    final unit = math.min(size.width / 8, 92.0);
    for (final factor in [1.0, 1.45, 2.25, 3.35]) {
      canvas.drawCircle(center, unit * factor, paint);
    }
    for (final direction in [-1, 1]) {
      canvas.drawLine(center + Offset(unit * direction, 0), center + Offset(size.width * direction / 2, 0), paint);
    }
  }

  @override
  bool shouldRepaint(_PartyRings oldDelegate) => oldDelegate.tone != tone || oldDelegate.y != y;
}
