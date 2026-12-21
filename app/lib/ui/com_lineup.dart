import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../com.dart';
import '../l10n/language.dart';
import '../state.dart';
import 'card_styles.dart';
import 'font_choices.dart';
import 'profile_banner.dart';
import 'profile_card.dart' show showProfile;
import 'role_name.dart';
import 'theme.dart';

/// Leader in the middle, followed by the two inner seats and then the outer seats.
class ComLineup extends StatelessWidget {
  const ComLineup(this.state, this.group, this.members, this.current, this.selected, this.invite, {super.key});
  final AppState state;
  final Group group;
  final List<PartyMember> members;
  final ComState current;
  final ComRank selected;
  final VoidCallback? invite;

  ComRank? _rank(String id) =>
      id == state.user?.id ? selected : current.partyRanks[id]?.where((r) => r.size == selected.size).firstOrNull;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) {
      final desktop = MediaQuery.sizeOf(context).width >= 820 && space.maxWidth >= 490;
      final gap = desktop ? (space.maxWidth >= 720 ? 14.0 : 9.0) : 3.0;
      final width = (space.maxWidth - 6 * gap) / 5;
      final diameter = (space.maxWidth / 6.7).clamp(34.0, 76.0);
      final axis = diameter + 12;
      final height = ProfileBanner.heightFor(width) + 32 + MediaQuery.textScalerOf(context).scale(129);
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
                  child: _seat(context, i, desktop, width, desktop ? height : axis, diameter),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _seat(BuildContext context, int i, bool desktop, double width, double extent, double diameter) {
    if (i >= members.length) {
      final border = desktop
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Colors.white12),
            )
          : const CircleBorder(side: BorderSide(color: Colors.white24));
      final button = Material(
        color: panelColor.withValues(alpha: .8),
        shape: border,
        child: InkWell(
          customBorder: border,
          onTap: invite,
          child: SizedBox(
            height: desktop ? extent : diameter,
            width: desktop ? width : diameter,
            child: Icon(
              Icons.add_rounded,
              size: desktop ? 36 : diameter * .54,
              color: invite == null ? Colors.white24 : mutedText,
            ),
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
    final member = members[i];
    final user = group.memberById(member.id) ?? User(member.id, member.username);
    final rank = _rank(user.id);
    final leader = i == 0;
    final size = leader ? extent : diameter;
    final card = desktop
        ? SizedBox(
            height: extent,
            child: _PlayerCard(state, group, user, rank, leader, key: ValueKey(user.id)),
          )
        : Column(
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
                        child: Avatar(user.username, size: size - 10),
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
              if (rank != null) ...[
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    context.l10n.comEloValue('${rank.rating}'),
                    style: TextStyle(fontSize: 11, color: leader ? accent : mutedText, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          );
    return Tooltip(
      message: user.username,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => showProfile(context, state, user, server: group),
        child: card,
      ),
    );
  }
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
  const _PlayerCard(this.state, this.group, this.user, this.rank, this.leader, {super.key});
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
  late final profile = cards.load(widget.user.id, widget.group.id);
  @override
  Widget build(BuildContext context) => FutureBuilder<Profile>(
    future: profile,
    initialData: cards.peek(widget.user.id, widget.group.id),
    builder: (context, snapshot) {
      final person = widget.user;
      final me = widget.state.user?.id == person.id;
      final look = snapshot.data?.look ?? (me ? cards.myLook : null);
      final style = cardStyleOf(look?.cardStyle);
      final banner = ProfileBanner.colorOf(person.username, look);
      final top = style.top(banner);
      final role = widget.group.rolesOf(person).where((r) => !r.plain).firstOrNull;
      final rank = widget.rank;
      return StyledCard(
        style: style,
        banner: banner,
        radius: 14,
        blur: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final pad = w < 125 ? 7.0 : 11.0;
            final header = ProfileBanner.heightFor(w);
            final size = (w * .34).clamp(32.0, 54.0);
            final tone = CardTone.muted(context);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: header + size / 2 + 5,
                  child: Stack(
                    children: [
                      CardEffectOver(
                        child: ProfileBanner(userId: person.id, username: person.username, look: look, height: header),
                      ),
                      Positioned(
                        left: pad,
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
                    padding: EdgeInsets.fromLTRB(pad, 5, pad, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RoleName.of(
                          widget.group.nicknameOf(person.username) ?? person.name,
                          role,
                          overflow: TextOverflow.ellipsis,
                          style: nameStyleOf(
                            person.username,
                            const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                          ),
                        ),
                        Text(
                          person.username,
                          style: TextStyle(color: tone, fontSize: 11),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const Spacer(),
                        if (rank != null)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 7),
                            decoration: BoxDecoration(color: style.box(banner), borderRadius: BorderRadius.circular(9)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  rank.placed ? rank.title : context.l10n.comUnranked,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: tone, fontSize: 11, fontWeight: FontWeight.w600),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    context.l10n.comEloValue('${rank.rating}'),
                                    style: TextStyle(
                                      color: CardTone.accentOf(context),
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    context.l10n.comRecord('${rank.losses}', '${rank.wins}'),
                                    style: TextStyle(color: tone, fontSize: 11),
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
