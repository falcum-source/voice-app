part of 'com_view.dart';

/// Loads who [user] is for their COM profile, again whenever [version] changes. What was there stays up meanwhile.
class _ComPlayer extends StatefulWidget {
  const _ComPlayer(this.state, this.user, this.groupId, {required this.version, required this.builder});
  final AppState state;
  final User user;
  final String groupId;
  final (String?, int) version;

  /// [settled]: it's loaded, or it can't be.
  final Widget Function(BuildContext context, Profile? profile, bool settled) builder;

  @override
  State<_ComPlayer> createState() => _ComPlayerState();
}

class _ComPlayerState extends State<_ComPlayer> {
  late final cards = widget.state.profileCards;
  late Future<Profile> profile = cards.load(widget.user.id, widget.groupId);

  @override
  void didUpdateWidget(_ComPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.version != widget.version) {
      profile = cards.load(widget.user.id, widget.groupId, force: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Profile>(
    future: profile,
    initialData: cards.peek(widget.user.id, widget.groupId),
    builder: (context, snapshot) => widget.builder(context, snapshot.data, snapshot.hasData || snapshot.hasError),
  );
}

/// How [user]'s card looks in COM. Your own follows what you just changed.
ProfileLook? _comLook(AppState state, User user, Profile? profile) =>
    (user.id == state.user?.id ? state.profileCards.myComLook : null) ?? profile?.look.inCom(profile.comCard);

/// The banner over [user]'s COM profile: the one they picked, else the one the server gives. [automatic]: as if they
/// hadn't picked one. Yours follows what you just picked.
ComBanner _bannerFor(AppState state, User user, Profile? profile, {bool automatic = false}) {
  final picked = user.id == state.user?.id ? state.profileCards.myComBanner : profile?.comBanner;
  return comBannerOf(automatic ? null : picked, or: profile?.comBannerAuto);
}

/// Gives what's under it on the profile the [banner]'s colours: the boxes with their stats, the graph.
class _BannerTone extends InheritedWidget {
  const _BannerTone(this.banner, {required super.child});
  final ComBanner banner;

  static ComBanner? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_BannerTone>()?.banner;

  /// For figures and lines; the app's accent where there's no banner.
  static Color of(BuildContext context) => _of(context)?.accent ?? accent;
  static Color box(BuildContext context) => switch (_of(context)) {
    final banner? => Color.alphaBlend(Color.lerp(banner.shade, banner.accent, .3)!.withValues(alpha: .3), surfaceColor),
    _ => surfaceColor,
  };
  static Color line(BuildContext context) => Color.lerp(lineColor, _of(context)?.accent, .24)!;

  @override
  bool updateShouldNotify(_BannerTone old) => old.banner != banner;
}

/// Whether you can put up [banner]: the server says on your own [profile] which are yours. The owners and Destinova's
/// admins have them all.
bool _bannerMine(Profile? profile, ComBanner banner) =>
    CardAccess.now.value.all || profile?.comBanners.contains(banner.id) == true;

/// The top of a COM profile: the banner from edge to edge, with who it is and their Elo in [rank]'s mode below it.
class _ComHero extends StatelessWidget {
  const _ComHero(
    this.state,
    this.user,
    this.profile,
    this.banner, {
    required this.rank,
    required this.gameName,
    required this.inset,
    required this.wide,
    required this.settled,
    required this.onChange,
  });
  final AppState state;
  final User user;
  final Profile? profile;
  final ComBanner banner;
  final ComRank rank;
  final String? gameName;
  final double inset;
  final bool wide, settled;

  /// Opens the choice of banners; null on someone else's profile.
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) {
      final s = context.l10n;
      final width = space.maxWidth;
      final height = wide ? (width / 6.8).clamp(150.0, 300.0) : (width / 3).clamp(112.0, 210.0);
      final avatar = wide ? 124.0 : 84.0;
      final sink = avatar * (wide ? .46 : .5);
      final name = Text(
        state.group?.nicknameOf(user.username) ?? user.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: nameStyleOf(
          user.username,
          TextStyle(fontSize: wide ? 32 : 25, height: 1.15, fontWeight: FontWeight.w800),
        ),
      );
      final about = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          name,
          const SizedBox(height: 2),
          Text(user.username, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ComProfileState._label),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              if (gameName != null) _chip(banner, const Icon(Icons.sports_esports_outlined, size: 15), gameName!),
              _chip(banner, ComEmblem.of(rank, size: 16), '${rank.mode}  ${rank.placed ? rank.title : s.comUnranked}'),
              if (profile?.serverJoinedAt case final joined?)
                _chip(
                  banner,
                  const Icon(Icons.calendar_today_outlined, size: 13),
                  MaterialLocalizations.of(context).formatShortDate(joined.toLocal()),
                  tooltip: s.comJoinedOn,
                ),
            ],
          ),
        ],
      );
      final elo = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            s.comEloValue('${rank.rating}'),
            style: TextStyle(
              color: banner.accent,
              fontSize: wide ? 34 : 25,
              height: 1.1,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          SizedBox(width: wide ? 12 : 8),
          ComEmblem.of(rank, size: wide ? 54 : 34),
        ],
      );
      final change = onChange == null
          ? null
          : wide
          ? OutlinedButton.icon(
              onPressed: onChange,
              icon: const Icon(Icons.wallpaper_rounded, size: 18),
              label: Text(s.comBannerChange),
              style: OutlinedButton.styleFrom(
                foregroundColor: banner.accent,
                side: BorderSide(color: banner.accent.withValues(alpha: .5)),
                shape: const StadiumBorder(),
              ),
            )
          : IconButton(
              tooltip: s.comBannerChange,
              onPressed: onChange,
              icon: const Icon(Icons.wallpaper_rounded, size: 19),
              style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
            );
      return Stack(
        clipBehavior: Clip.none,
        children: [
          // Its colours run on into the page.
          Positioned(
            left: 0,
            right: 0,
            top: height - 1,
            height: wide ? 460 : 340,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .4, 1],
                    colors: [
                      banner.shade.withValues(alpha: .96),
                      Color.lerp(banner.shade, banner.accent, .1)!.withValues(alpha: .6),
                      banner.shade.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: height,
                // Not one banner first and theirs a moment later.
                child: settled
                    ? AnimatedSwitcher(
                        duration: Motion.time(context, 260),
                        child: ComBannerView(banner, key: ValueKey(banner.id)),
                      )
                    : ColoredBox(color: banner.shade),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: (wide ? 1480 : 700) + inset * 2),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(inset, 14, inset, 0),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(width: avatar + 26),
                              Expanded(child: about),
                              const SizedBox(width: 20),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  elo,
                                  if (change != null) ...[const SizedBox(height: 10), change],
                                ],
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // The Elo stands beside the picture, and shrinks before it runs into it.
                              Container(
                                height: sink,
                                padding: EdgeInsets.only(left: avatar + 14),
                                alignment: Alignment.topRight,
                                child: FittedBox(fit: BoxFit.scaleDown, child: elo),
                              ),
                              about,
                            ],
                          ),
                  ),
                ),
              ),
            ],
          ),
          Positioned.fill(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: (wide ? 1480 : 700) + inset * 2),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(inset, height - avatar + sink, inset, 0),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Container(
                      decoration: BoxDecoration(color: banner.shade, shape: BoxShape.circle),
                      padding: EdgeInsets.all(wide ? 6 : 4),
                      child: Avatar(
                        user.username,
                        size: avatar - (wide ? 12 : 8),
                        status: state.statusOf(user),
                        statusRing: banner.shade,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!wide && change != null) Positioned(top: 8, right: 8, child: change),
        ],
      );
    },
  );

  Widget _chip(ComBanner banner, Widget icon, String text, {String? tooltip}) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: banner.accent.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: banner.accent.withValues(alpha: .26)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconTheme.merge(
            data: IconThemeData(color: banner.accent),
            child: icon,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }
}

/// The banners you have, to put one over your COM profile. True once a choice is saved.
class _ComBannerPicker extends StatefulWidget {
  const _ComBannerPicker(this.state, this.groupId, this.profile, this.christmas);
  final ComChristmas? christmas;
  final AppState state;
  final String groupId;
  final Profile? profile;
  @override
  State<_ComBannerPicker> createState() => _ComBannerPickerState();
}

class _ComBannerPickerState extends State<_ComBannerPicker> {
  late final picked = widget.state.profileCards.myComBanner;

  /// The id being saved, '' for the automatic one.
  String? saving;

  Future<void> _save(String? id) async {
    if (saving != null) return;
    if (id == picked) return Navigator.pop(context);
    final session = (widget.state.api.token, widget.state.user?.id);
    setState(() => saving = id ?? '');
    try {
      final saved = await widget.state.api.setComBanner(widget.groupId, id);
      if (session != (widget.state.api.token, widget.state.user?.id)) return;
      widget.state.profileCards.myComBanner = saved;
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = null);
      showError(context, e);
    }
  }

  /// Which are listed: one kind of the scenes, [_comCards], [_cards], or all of them.
  Object? only;
  static const _comCards = 'com', _cards = 'cards';
  String search = '';
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _list(VoidCallback change) {
    setState(change);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  static String _kindName(AppLocalizations s, ComBannerKind kind) => switch (kind) {
    ComBannerKind.painted => s.comBannerPainted,
    ComBannerKind.comic => s.comBannerComic,
    ComBannerKind.ink => s.comBannerInk,
    ComBannerKind.print => s.comBannerPrint,
    ComBannerKind.dream => s.comBannerDream,
    ComBannerKind.pixel => s.comBannerPixel,
    ComBannerKind.dusk => s.comBannerDusk,
    ComBannerKind.plans => s.comBannerPlans,
    ComBannerKind.wild => s.comBannerWild,
    ComBannerKind.legend => s.comBannerLegend,
    ComBannerKind.christmas => s.comBannerChristmas,
  };

  /// The groups you have any of: what it is, its name, a line about it, its banners. Those you don't have don't show.
  List<(Object, String, String?, List<ComBanner>)> _groups(AppLocalizations s) {
    final gifts = widget.christmas;
    List<ComBanner> mine(List<ComBanner> banners) => [
      for (final b in banners)
        if (_bannerMine(widget.profile, b)) b,
    ];
    return [
      for (final kind in ComBannerKind.values)
        (
          kind,
          _kindName(s, kind),
          kind == ComBannerKind.christmas && gifts?.goesOn == true
              ? s.comChristmasMore(gifts!.banners.length, gifts.total!)
              : null,
          mine(comBannersOf(kind)),
        ),
      (_comCards, s.comBannerCards, s.comBannerCardsHint, mine(cardComBanners)),
      (_cards, s.comBannerStyles, s.comBannerStylesHint, mine(styleComBanners)),
    ].where((group) => group.$4.isNotEmpty).toList();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final user = widget.state.user;
    if (user == null) return const SizedBox.shrink();
    final phone = MediaQuery.sizeOf(context).width < 700;
    final field = TextField(
      decoration: InputDecoration(hintText: s.search, prefixIcon: const Icon(Icons.search, size: 20), isDense: true),
      inputFormatters: [LengthLimitingTextInputFormatter(40)],
      onChanged: (value) => _list(() => search = value.trim()),
    );
    return ValueListenableBuilder(
      valueListenable: CardAccess.now,
      builder: (context, _, _) => _dialog(context, s, user, phone, field, _groups(s)),
    );
  }

  Widget _dialog(
    BuildContext context,
    AppLocalizations s,
    User user,
    bool phone,
    Widget field,
    List<(Object, String, String?, List<ComBanner>)> groups,
  ) {
    final only = groups.any((group) => group.$1 == this.only) ? this.only : null;
    final words = search.toLowerCase();
    final sections = [
      for (final (what, name, detail, banners) in groups)
        if (only == null || only == what)
          (
            name,
            detail,
            [
              for (final b in banners)
                if (b.name.toLowerCase().contains(words)) b,
            ],
          ),
    ].where((section) => section.$3.isNotEmpty).toList();
    final chips = [
      if (groups.length > 1)
        for (final (what, name) in <(Object?, String)>[
          (null, s.comStaffAll),
          for (final group in groups) (group.$1, group.$2),
        ])
          ChoiceChip(
            label: Text(name),
            selected: only == what,
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => _list(() => this.only = what),
          ),
    ];
    final text = MediaQuery.textScalerOf(context);
    // The list for this width. A phone's keyboard changes the height with every frame it slides, which the list sees to
    // by itself: the same one again, and none of what's in it is made anew.
    Widget? list;
    double? listWidth;
    return Dialog(
      backgroundColor: pageDialogColor,
      clipBehavior: Clip.antiAlias,
      insetPadding: EdgeInsets.symmetric(horizontal: phone ? 12 : 40, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 10, 6),
              child: Row(
                children: [
                  Expanded(child: Text(s.comBannerChoose, style: _ComProfileState._title)),
                  if (!phone) SizedBox(width: 240, child: field),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: s.close,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            if (phone) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: field),
            if (chips.isEmpty)
              const SizedBox.shrink()
            else if (phone)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(spacing: 6, children: chips),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                child: Wrap(spacing: 6, runSpacing: 6, children: chips),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, space) {
                  if (listWidth == space.maxWidth) return list!;
                  listWidth = space.maxWidth;
                  final columns = space.maxWidth < 560 ? 1 : 2;
                  final width = (space.maxWidth - 40 - 12 * (columns - 1)) / columns;
                  return list = CustomScrollView(
                    controller: _scroll,
                    slivers: [
                      if (only == null && search.isEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                          sliver: SliverToBoxAdapter(
                            child: _tile(
                              _bannerFor(widget.state, user, widget.profile, automatic: true),
                              null,
                              s.comBannerAuto,
                              detail: s.comBannerAutoHint,
                            ),
                          ),
                        ),
                      if (sections.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Center(
                              child: Text(
                                search.isEmpty ? s.comBannerEmpty : s.comBannerNone,
                                textAlign: TextAlign.center,
                                style: _ComProfileState._label,
                              ),
                            ),
                          ),
                        ),
                      for (final (title, detail, banners) in sections) ...[
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          sliver: SliverToBoxAdapter(child: _section(title, detail)),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          // Hundreds of them: only what's in sight is drawn.
                          sliver: SliverGrid.builder(
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: columns,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 10,
                              mainAxisExtent: width / 5 + 10 + text.scale(14) * 1.5,
                            ),
                            itemCount: banners.length,
                            itemBuilder: (_, i) => KeyedSubtree(
                              key: ValueKey(banners[i].id),
                              child: _tile(banners[i], banners[i].id, banners[i].name),
                            ),
                          ),
                        ),
                      ],
                      const SliverToBoxAdapter(child: SizedBox(height: 22)),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, [String? detail]) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        if (detail != null) ...[const SizedBox(height: 3), Text(detail, style: _ComProfileState._label)],
      ],
    ),
  );

  Widget _tile(ComBanner banner, String? id, String name, {String? detail}) {
    final active = picked == id;
    return Semantics(
      selected: active,
      button: true,
      label: name,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            clipBehavior: Clip.antiAlias,
            color: banner.shade,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: active ? accent : lineColor, width: active ? 2 : 1),
            ),
            child: InkWell(
              onTap: saving == null ? () => _save(id) : null,
              child: AspectRatio(
                aspectRatio: detail == null ? 5 : 6.8,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ComBannerView(banner, still: true),
                    if (saving == (id ?? ''))
                      const ColoredBox(
                        color: Colors.black45,
                        child: Center(
                          child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4)),
                        ),
                      ),
                    if (active)
                      Align(
                        alignment: Alignment.topRight,
                        child: Container(
                          margin: const EdgeInsets.all(7),
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(color: Colors.black87, shape: BoxShape.circle),
                          child: Icon(Icons.check_rounded, size: 15, color: accent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w700, color: active ? accent : null),
          ),
          if (detail != null) Text(detail, style: _ComProfileState._label),
        ],
      ),
    );
  }
}

/// "You got a Christmas banner": the one of today, moving, with a button to put it over your COM profile.
class _ComGift extends StatefulWidget {
  const _ComGift(this.state, this.groupId, this.banner, this.christmas);
  final AppState state;
  final String groupId;
  final ComBanner banner;
  final ComChristmas christmas;
  @override
  State<_ComGift> createState() => _ComGiftState();
}

class _ComGiftState extends State<_ComGift> {
  bool saving = false;

  Future<void> _use() async {
    final session = (widget.state.api.token, widget.state.user?.id);
    setState(() => saving = true);
    try {
      final saved = await widget.state.api.setComBanner(widget.groupId, widget.banner.id);
      if (session == (widget.state.api.token, widget.state.user?.id)) widget.state.profileCards.myComBanner = saved;
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final got = widget.christmas.banners.length, total = widget.christmas.total;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      title: Text(s.comChristmasTitle, textAlign: TextAlign.center),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(aspectRatio: 3, child: ComBannerView(widget.banner)),
            ),
            const SizedBox(height: 14),
            Text(widget.banner.name, style: _ComProfileState._title, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(
              widget.christmas.goesOn
                  ? s.comChristmasMore(got, total!)
                  : got == total
                  ? s.comChristmasAll
                  : s.comChristmasKeep,
              textAlign: TextAlign.center,
              style: _ComProfileState._label,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.close)),
        FilledButton(onPressed: saving ? null : _use, child: Text(s.comBannerUse)),
      ],
    );
  }
}
