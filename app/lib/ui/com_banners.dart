part of 'card_styles.dart';

// The banners across the top of COM profiles. Each is a card's and for whoever has that card: the scenes here and in
// com_banners_more.dart go with the cards of batch claude-2 (card_upcoming_claude2.dart), every other card has one of
// its own. The Christmas ones can also be collected (server/com-christmas.mjs). Drawn like the cards themselves, on a grid 150 units high and as wide as the place they're
// in, so the same banner fits a wide window and a phone.

class ComBanner {
  const ComBanner(this.id, this.name, {required this.shade, required this.accent, this.style});

  /// Kept with the profile, for good: never reuse or rename one. The server knows the same ones (com-banners.mjs).
  final String id;
  final String name;

  /// The dark it fades into on the page below, and a light colour that goes with it.
  final Color shade, accent;

  /// The card it's made of; null for a scene, which has a card made of it instead.
  final CardStyle? style;

  /// The card whoever puts it up needs.
  String get card => style?.id ?? 'claude2-$id';
}

/// For a profile whose card has no banner of its own: quiet, and nothing to pick.
const plainComBanner = ComBanner('com', 'COM', shade: Color(0xFF0F131C), accent: Color(0xFFB9C6DC));

/// The first scenes.
const newComBanners = <ComBanner>[
  ComBanner('clutch', 'Clutch or Kick', shade: Color(0xFF16060A), accent: Color(0xFFFF3B47)),
  ComBanner('sigil', 'Night Sigil', shade: Color(0xFF0C0C0E), accent: Color(0xFFE9E9EE)),
  ComBanner('starfall', 'Starfall', shade: Color(0xFF0B1440), accent: Color(0xFF9DB8FF)),
  ComBanner('panels', 'Last Page', shade: Color(0xFF2B141D), accent: Color(0xFFFF9DB2)),
  ComBanner('great-wave', 'Great Wave', shade: Color(0xFF0B2A44), accent: Color(0xFFF1D8A2)),
  ComBanner('jade-dragon', 'Jade Dragon', shade: Color(0xFF06211E), accent: Color(0xFF6FE3B4)),
  ComBanner('insert-coin', 'Arcade Night', shade: Color(0xFF150B33), accent: Color(0xFFFFD24A)),
  ComBanner('last-train', 'Last Train', shade: Color(0xFF251537), accent: Color(0xFFFFB489)),
  ComBanner('site-plan', 'Site Plan', shade: Color(0xFF08213D), accent: Color(0xFF8FD0FF)),
  ComBanner('jelly-drift', 'Jelly Drift', shade: Color(0xFF070F33), accent: Color(0xFFFF9BE8)),
];

/// One for each COM card, under the card's own id and name.
final cardComBanners = <ComBanner>[
  for (final style in upcomingComCardStyles)
    ComBanner(
      style.id,
      style.name,
      shade: _comShade(style.decor),
      accent: Color.lerp(style.frame!.first, style.frame!.last, .4)!,
      style: style,
    ),
];

/// One for every other card in the app.
final styleComBanners = <ComBanner>[
  for (final style in allCardStyles)
    if (_firstPlaces.containsKey(style.id) || _cardPlaces.containsKey(style.id)) _styleBanner(style),
];

ComBanner _styleBanner(CardStyle style) {
  final hue = _cardHue(style);
  var shade = Color(isLightCardColor(Color(hue.low)) ? _mix(hue.near, 0xff10131f, .72) : hue.top);
  // The page under it is dark, with light words.
  while (shade.computeLuminance() > .06) {
    shade = Color.lerp(shade, const Color(0xff0c0e16), .2)!;
  }
  var accent = Color(_mix(hue.light, 0xffffffff, .22));
  while (accent.computeLuminance() < .28) {
    accent = Color.lerp(accent, const Color(0xffffffff), .15)!;
  }
  return ComBanner(style.id, style.name, shade: shade, accent: accent, style: style);
}

final _comBanners = {
  for (final banner in [...newComBanners, ...moreComBanners, ...cardComBanners, ...styleComBanners]) banner.id: banner,
};

/// The banner a COM profile shows: the one they picked, else the one that goes with the card they wear in COM, else the
/// plain one.
ComBanner comBannerOf(String? picked, {String? cardStyle}) =>
    _comBanners[picked] ?? _cardBanner(cardStyle) ?? plainComBanner;

/// The banner that goes with a card: its own, for one of batch claude-2 the scene it's made of, and for one put together
/// in the Customise menu its colours' or its frame's.
ComBanner? _cardBanner(String? id) {
  if (id == null || id == 'plain' || id == 'banner') return null;
  if (id.startsWith('claude2-')) return _comBanners[id.substring('claude2-'.length)];
  if (id.startsWith('mix_')) {
    final parts = CardParts.of(id);
    return _cardBanner(parts.custom ? 'custom' : parts.colours) ?? _comBanners[parts.frame];
  }
  return _comBanners[id] ?? (customCardColors(id) == null ? null : _comBanners['custom']);
}

/// Draws [banner] over the whole of its box. It moves with the cards' clock while it's in sight, unless [still].
class ComBannerView extends StatefulWidget {
  const ComBannerView(this.banner, {this.still = false, super.key});
  final ComBanner banner;
  final bool still;

  @override
  State<ComBannerView> createState() => _ComBannerViewState();
}

class _ComBannerViewState extends State<ComBannerView> {
  /// Whether it's within the list it's in: scrolled out of sight it stands still, like the cards.
  bool _onScreen = true;
  bool _queued = false;
  ScrollPosition? _scroll;

  /// Shows a still sample as a picture while its list is moving on a phone. There all of its shapes are worked out
  /// again for every frame of the scroll, although they were painted once. (Windows keeps pictures of them itself.)
  SnapshotController? _picture;

  /// Whether the list a still sample is in is moving.
  ValueNotifier<bool>? _moving;

  @override
  void initState() {
    super.initState();
    _Layers.hold();
    if (!widget.still || kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return;
    _picture = SnapshotController();
    _Paintings.changes.addListener(_paintingRead);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_picture != null) {
      final moving = Scrollable.maybeOf(context)?.position.isScrollingNotifier;
      if (moving != _moving) {
        _moving?.removeListener(_move);
        _moving = moving?..addListener(_move);
      }
      _move();
    }
    final scroll = widget.still ? null : Scrollable.maybeOf(context)?.position;
    if (scroll == _scroll) return;
    _scroll?.removeListener(_queueLook);
    _scroll = scroll?..addListener(_queueLook);
    _queueLook();
  }

  @override
  void dispose() {
    _scroll?.removeListener(_queueLook);
    _moving?.removeListener(_move);
    if (_picture != null) _Paintings.changes.removeListener(_paintingRead);
    _picture?.dispose();
    _Layers.release();
    super.dispose();
  }

  // Straight to the picture and not through setState: a list can stop in the middle of its layout.
  void _move() => _picture!.allowSnapshotting = _moving?.value ?? false;

  /// The picture was taken without the painting.
  void _paintingRead() {
    if (_pictured.containsKey(widget.banner.id)) _picture!.clear();
  }

  // Once the frame is drawn: a scroll can move the list mid-layout, when nothing may be measured.
  void _queueLook() {
    if (_queued || _scroll == null) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) _look();
    });
  }

  void _look() {
    final box = context.findRenderObject(), view = _scroll?.context.storageContext.findRenderObject();
    if (box is! RenderBox || view is! RenderBox || !box.hasSize || !view.hasSize) return;
    final at = MatrixUtils.transformRect(box.getTransformTo(view), Offset.zero & box.size);
    final onScreen = at.overlaps(Offset.zero & view.size);
    if (onScreen != _onScreen) setState(() => _onScreen = onScreen);
  }

  @override
  Widget build(BuildContext context) {
    final drawn = RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        isComplex: true,
        painter: _BannerPainter(
          widget.banner,
          widget.still || !_onScreen ? null : whileShown(context, _StyledCardState._turn),
          still: widget.still,
        ),
      ),
    );
    final picture = _picture;
    if (picture == null) return drawn;
    // The boundary inside keeps what was painted, so going over to the picture and back paints nothing again.
    return RepaintBoundary(
      child: SnapshotWidget(controller: picture, mode: SnapshotMode.permissive, autoresize: true, child: drawn),
    );
  }
}

class _BannerPainter extends CustomPainter {
  _BannerPainter(this.banner, this.clock, {required this.still}) : super(repaint: Listenable.merge([clock, _Paintings.changes]));
  final ComBanner banner;
  final Listenable? clock;

  /// A picture that never moves: always the same moment.
  final bool still;

  @override
  void paint(Canvas canvas, Size size) => still
      ? _Layers.directly(() => paintComBanner(canvas, size, banner, .12))
      : paintComBanner(canvas, size, banner, _StyledCardState._turn.value);

  @override
  bool shouldRepaint(_BannerPainter old) => old.banner != banner || old.clock != clock || old.still != still;
}

/// One frame of a banner, [time] from 0 to 1 through its loop.
@visibleForTesting
void paintComBanner(Canvas canvas, Size size, ComBanner banner, double time) {
  if (size.isEmpty) return;
  _BannerArt(canvas, time, banner, size).paint();
}

/// [_ComArt] on a banner's grid: [high] units high, [end] wide.
class _BannerArt extends _ComArt {
  _BannerArt(Canvas canvas, this.time, this.banner, this.size)
    : end = size.width / size.height * high,
      super(canvas, time * pi * 2, banner.style?.decor ?? CardDecor.comTide);

  static const high = 150.0;
  final ComBanner banner;
  final double time;
  final Size size;

  @override
  final double end;

  @override
  Object get scene => banner.id;

  /// Where the main thing in the picture stands: right of the profile picture, which covers the bottom left.
  double get mid => end * (end < 560 ? .64 : .59);

  /// Smaller on a narrow banner, for what has to share its width.
  double get fit => (end / 960).clamp(.5, 1);

  void paint() {
    final scale = size.height / high;
    c.save();
    c.save();
    c.clipRect(Offset.zero & size);
    c.scale(scale);
    _area(Rect.fromLTRB(0, 0, end, high), scale, scale);
    switch (banner.style) {
      case null:
        drawNew(banner.id);
      case final style when style.decor.isCom:
        drawForCard();
      case final style:
        drawForStyle(style);
    }
    _drift();
    c.restore();
    c.scale(scale);
    if (banner.id == 'starfall') starfallEdge();
    c.restore();
  }

  /// What floats across the banner.
  void _drift() {
    final mote = switch (decor) {
      _ when banner.style == null => bannerMotes(banner.id),
      CardDecor.comTide => (_ComMote.dust, 0xff9bffff, 0xffe2feff, true),
      CardDecor.comAscent => (_ComMote.leaf, 0xffff5844, 0xffffd1a2, false),
      CardDecor.comNeon => (_ComMote.streak, 0xffff7ff2, 0xff92fcff, false),
      CardDecor.comFrost => (_ComMote.dust, 0xffffffff, 0xffd6f6ff, false),
      CardDecor.comEclipse => (_ComMote.ember, 0xffffb632, 0xffffef91, true),
      _ => _comMotes(decor),
    };
    if (mote == null) return;
    final count = (end / 30).round();
    for (int i = 0; i < count; i++) {
      final t = (time + i * .618034) % 1;
      final x = end * ((i + .5) * .754877 % 1) + 9 * sin(phase + i * 2);
      _paintComMote(
        c,
        ink..shader = null,
        mote,
        Offset(x, high * (mote.$4 ? 1 - t : t)),
        .75 + i % 4 * .22,
        .8 * sin(t * pi),
        phase + i,
        i % 3 == 0,
      );
    }
  }

  /// [art] on its own grid, moved so that its ([fromX], [fromY]) stands at ([x], [y]), [s] times as big.
  void place(double x, double y, double s, void Function() art, {double fromX = 0, double fromY = 0, double turn = 0}) {
    final across = _across, down = _down;
    c.save();
    c.translate(x, y);
    if (turn != 0) c.rotate(turn);
    c.scale(s);
    c.translate(-fromX, -fromY);
    _across *= s;
    _down *= s;
    art();
    _across = across;
    _down = down;
    c.restore();
  }

  /// The same thing drawn at both ends of the banner, the right one mirrored.
  void bothEnds(void Function() art) {
    art();
    c.save();
    c.translate(end, 0);
    c.scale(-1, 1);
    art();
    c.restore();
  }

  /// A number from 0 to 1 that's always the same for [i].
  double any(int i, [int kind = 0]) => (i * .618034 + kind * .377 + .5 * sin(i * 12.9898 + kind * 4.1)) % 1;

  /// The top of rolling land at [x].
  double _land(double x, double height, double shift) =>
      height * (.62 * sin(x * .021 + shift) + .27 * sin(x * .047 + shift * 2.3) + .11 * sin(x * .13 + shift * 1.7));

  void land(double y, double height, double shift, int color) {
    final path = Path()..moveTo(-4, 200);
    for (double x = -4; x <= end + 4; x += 4) {
      path.lineTo(x, y + _land(x, height, shift));
    }
    c.drawPath(
      path
        ..lineTo(end + 4, 200)
        ..close(),
      pen(color),
    );
  }

  /// A row of sharp peaks, their lit side in [lit].
  void peaks(double y, double height, double step, int seed, int color, int lit) {
    final dark = Path(), light = Path();
    for (int i = -1; i * step < end + step; i++) {
      final x = i * step + step * .5 * any(i + 40, seed), top = y - height * (.45 + .55 * any(i + 40, seed + 1));
      final half = step * (.8 + .35 * any(i + 40, seed + 2));
      dark
        ..moveTo(x - half, y)
        ..lineTo(x, top)
        ..lineTo(x + half, y)
        ..close();
      final fall = y - top;
      light
        ..moveTo(x, top)
        ..lineTo(x + half, y)
        ..lineTo(x + half * .42, y)
        ..lineTo(x + half * .3, top + fall * .62)
        ..lineTo(x + half * .1, top + fall * .5)
        ..close();
    }
    c.drawPath(dark, pen(color));
    c.drawPath(light, pen(lit));
  }

  /// Light falling off to nothing: from [top] at [y] to clear at [y2], over the whole width.
  void fade(double y, double y2, int top) => c.drawRect(
    Rect.fromLTRB(0, min(y, y2), end, max(y, y2)),
    pen(0xffffffff)
      ..shader = LinearGradient(
        begin: y < y2 ? Alignment.topCenter : Alignment.bottomCenter,
        end: y < y2 ? Alignment.bottomCenter : Alignment.topCenter,
        colors: [Color(top), Color(top & 0x00ffffff)],
      ).createShader(Rect.fromLTRB(0, min(y, y2), end, max(y, y2))),
  );

  /// Big letters centred on ([x], [y]). [lean] slants them, [width] only draws their outline.
  void words(
    String text,
    double x,
    double y,
    double height,
    int color, {
    int? to,
    double spacing = 0,
    double lean = 0,
    double width = 0,
  }) {
    final ink = Paint()
      ..style = width > 0 ? PaintingStyle.stroke : PaintingStyle.fill
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..color = Color(color);
    if (to != null) {
      ink.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(color), Color(to)],
      ).createShader(Rect.fromLTWH(0, height * .15, 10, height * .75));
    }
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Inter',
          fontWeight: FontWeight.w800,
          fontSize: height,
          height: 1,
          letterSpacing: spacing,
          foreground: ink,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    c.save();
    c.translate(x, y);
    if (lean != 0) c.transform(Matrix4.skewX(lean).storage);
    painter.paint(c, Offset(-(painter.width - spacing) / 2, -painter.height / 2));
    c.restore();
    painter.dispose();
  }

  /// A new moon, the dark part [aside] of its size to the right (or left) of the middle.
  void crescent(double x, double y, double r, double aside, int color) => c.drawPath(
    Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: r)),
      Path()..addOval(Rect.fromCircle(center: Offset(x + r * aside, y - r * .24), radius: r * .92)),
    ),
    pen(color),
  );

  /// A star with [points] long rays, [r] to their tips and [waist] of that between them.
  Path spark(double x, double y, double r, {int points = 4, double waist = .22, double turn = 0}) {
    final path = Path();
    for (int i = 0; i < points; i++) {
      final a = turn - pi / 2 + i * 2 * pi / points, half = pi / points;
      final tip = Offset.fromDirection(a, r), side = Offset.fromDirection(a + half, r * waist);
      if (i == 0) {
        path.moveTo(x + tip.dx, y + tip.dy);
      } else {
        path.lineTo(x + tip.dx, y + tip.dy);
      }
      path.lineTo(x + side.dx, y + side.dy);
    }
    return path..close();
  }
}
